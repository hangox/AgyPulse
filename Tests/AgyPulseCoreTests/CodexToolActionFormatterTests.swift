@testable import AgyPulseCore
import Foundation
import XCTest

final class CodexToolActionFormatterTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-codex-tool-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    func testExecWrapperAndShellBoilerplateStripping() {
        let execCmd = CodexToolActionFormatter.formatToolCall(
            name: "exec",
            rawArguments: #"text((await tools.exec_command({cmd:`cd /tmp/demo-project && swift test --filter Smoke`})))"#
        )
        XCTAssertEqual(execCmd.kind, .cmd)
        XCTAssertEqual(execCmd.text, "swift test --filter Smoke")
        XCTAssertEqual(execCmd.detail, "cd /tmp/demo-project && swift test --filter Smoke")

        let evalLoad = CodexToolActionFormatter.formatToolCall(
            name: "exec",
            rawArguments: #"await eval(load('r'))(`pwd; git status --short --branch`)"#
        )
        XCTAssertEqual(evalLoad.kind, .cmd)
        XCTAssertEqual(evalLoad.text, "git status --short --branch")

        let strictShell = CodexToolActionFormatter.summarizeShellCommand(
            "set -euo pipefail; pdfinfo report.pdf | head -20"
        )
        XCTAssertEqual(strictShell, "pdfinfo report.pdf | head -20")

        let patchExec = CodexToolActionFormatter.formatToolCall(
            name: "exec",
            rawArguments: "text(await tools.apply_patch(`*** Begin Patch\n*** Update File: Sources/App.swift\n@@\n+let x = 1`))"
        )
        XCTAssertEqual(patchExec.kind, .edit)
        XCTAssertEqual(patchExec.text, "App.swift")
        XCTAssertEqual(patchExec.detail, "Sources/App.swift")

        let webExec = CodexToolActionFormatter.formatToolCall(
            name: "exec",
            rawArguments: #"const r=await tools.web__run({open:[{ref_id:'https://example.org/docs'}]});"#
        )
        XCTAssertEqual(webExec.kind, .web)
        XCTAssertEqual(webExec.text, "https://example.org/docs")
    }

    func testStructuredFunctionCallsMaskCiphertextAndExtractSummaries() {
        let shellArr = CodexToolActionFormatter.formatToolCall(
            name: "shell",
            rawArguments: #"{"command":["/bin/zsh","-lc","pwd && ls -la /tmp/demo"],"workdir":"/tmp/demo"}"#
        )
        XCTAssertEqual(shellArr.kind, .cmd)
        XCTAssertEqual(shellArr.text, "ls -la /tmp/demo")

        let jsAction = CodexToolActionFormatter.formatToolCall(
            name: "js",
            rawArguments: #"{"code":"console.log(1)","title":"渲染页面检查"}"#
        )
        XCTAssertEqual(jsAction.kind, .tool)
        XCTAssertEqual(jsAction.text, "渲染页面检查")

        let spawnAction = CodexToolActionFormatter.formatToolCall(
            name: "spawn_agent",
            rawArguments: #"{"task_name":"lint_checker","message":"gAAAAABrICqtwjkaHJOdwbOX9vbZcmvtuUx"}"#
        )
        XCTAssertEqual(spawnAction.kind, .agent)
        XCTAssertEqual(spawnAction.text, "lint_checker")
        XCTAssertFalse(spawnAction.detail.contains("gAAAAAB"))

        let sendEncryptedOnly = CodexToolActionFormatter.formatToolCall(
            name: "send_message",
            rawArguments: #"{"target":"qa_runner","message":"gAAAAABrICsvhKuPy7btwwXvDV"}"#
        )
        XCTAssertEqual(sendEncryptedOnly.kind, .agent)
        XCTAssertEqual(sendEncryptedOnly.text, "qa_runner")

        let waitAction = CodexToolActionFormatter.formatToolCall(
            name: "wait_agent",
            rawArguments: #"{"timeout_ms":15000}"#
        )
        XCTAssertEqual(waitAction.kind, .agent)
        XCTAssertEqual(waitAction.text, "wait_agent 15s")

        let writeAction = CodexToolActionFormatter.formatToolCall(
            name: "write_file",
            rawArguments: #"{"path":"/workspace/docs/notes.md","text":"gAAAAABq4Vx4cfM1"}"#
        )
        XCTAssertEqual(writeAction.kind, .edit)
        XCTAssertEqual(writeAction.text, "notes.md")
        XCTAssertEqual(writeAction.detail, "/workspace/docs/notes.md")

        let readAction = CodexToolActionFormatter.formatToolCall(
            name: "read_file",
            rawArguments: #"{"path":"/workspace/README.md"}"#
        )
        XCTAssertEqual(readAction.kind, .read)
        XCTAssertEqual(readAction.text, "README.md")
    }

    func testTruncatedHeadSummaryExtractsArgumentsOverHeadLimit() throws {
        let longCmd = "pdfinfo /tmp/sample-document.pdf && " + String(repeating: "echo ok; ", count: 300)
        let inputLiteral = #"text(await tools.exec_command({cmd:`\#(longCmd)`}))"#
        let escapedInput = inputLiteral
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let giantLine = #"{"timestamp":"2026-12-18T10:00:00.000Z","type":"response_item","#
            + #""payload":{"type":"custom_tool_call","name":"exec","input":"\#(escapedInput)"}}"#
        XCTAssertGreaterThan(giantLine.utf8.count, CodexJSONLLineScanner.headPreviewLimit)

        let prefix = Data(giantLine.utf8.prefix(CodexJSONLLineScanner.headPreviewLimit))
        let summary = CodexJSONLLineScanner.extractHeadSummary(from: prefix)
        XCTAssertEqual(summary.type, .responseItem)
        XCTAssertEqual(summary.payloadType, "custom_tool_call")
        XCTAssertEqual(summary.payloadName, "exec")
        let extractedArgs = try XCTUnwrap(summary.payloadArguments)

        let action = CodexToolActionFormatter.formatToolCall(
            name: summary.payloadName ?? "exec",
            rawArguments: extractedArgs
        )
        XCTAssertEqual(action.kind, .cmd)
        XCTAssertTrue(action.text.hasPrefix("pdfinfo /tmp/sample-document.pdf"))
    }

    func testIncrementalRolloutEnrichesExecWrapperFromCompletedItemsAndTopDeltas() throws {
        let rolloutURL = tempDir.appendingPathComponent("rollout-enrich.jsonl")
        let lines1 = [
            makeTaskStarted(ts: "2026-12-18T10:00:00.000Z", window: 400_000),
            makeTurnContext(ts: "2026-12-18T10:00:00.100Z", model: "gpt-5-codex"),
            makeCustomExec(ts: "2026-12-18T10:00:01.000Z", input: #"store("r",`async(cmd)=>await tools.exec_command({cmd})`)"#),
            makeUsage(ts: "2026-12-18T10:00:02.000Z", input: 30_000, cached: 20_000, output: 120),
        ].joined(separator: "\n") + "\n"
        try Data(lines1.utf8).write(to: rolloutURL)

        let parser = CodexRolloutParser(modelCatalog: CodexModelsCatalogReader(codexDir: tempDir))
        let snap1 = try XCTUnwrap(parser.parseRollout(threadId: "t-enrich", rolloutPath: rolloutURL.path))
        XCTAssertEqual(snap1.stats.steps.first?.actions.first?.text, "exec")

        let appended = [
            makeCommandCompleted(ts: "2026-12-18T10:00:03.000Z", cmd: "pwd && git diff --stat"),
            makeCustomExec(ts: "2026-12-18T10:00:04.000Z", input: #"await eval(load('r'))(`cat README.md`)"#),
            makeUsage(ts: "2026-12-18T10:00:05.000Z", input: 42_000, cached: 30_000, output: 150),
            makeFileChangeCompleted(ts: "2026-12-18T10:00:05.500Z", path: "/workspace/Sources/Demo.swift"),
            makeCustomExec(ts: "2026-12-18T10:00:06.000Z", input: #"store("img",`view`)"#),
            makeUsage(ts: "2026-12-18T10:00:07.000Z", input: 49_000, cached: 41_000, output: 100),
            makeImageViewCompleted(ts: "2026-12-18T10:00:07.200Z", path: "file:///tmp/preview%20page.png"),
            makeCustomExec(ts: "2026-12-18T10:00:08.000Z", input: #"store("mcp",`call`)"#),
            makeUsage(ts: "2026-12-18T10:00:09.000Z", input: 53_000, cached: 48_000, output: 90),
            makeMcpCompleted(ts: "2026-12-18T10:00:09.100Z", server: "docs", tool: "search_api"),
            makeExtensionCompleted(ts: "2026-12-18T10:00:09.200Z", query: "https://example.com/guide"),
            makeSubAgentCompleted(ts: "2026-12-18T10:00:09.300Z", agentPath: "/root/qa_worker"),
        ].joined(separator: "\n") + "\n"
        try appendLines(appended, to: rolloutURL)

        let snap2 = try XCTUnwrap(parser.parseRollout(threadId: "t-enrich", rolloutPath: rolloutURL.path))
        XCTAssertNotEqual(snap1.stats.stepsFingerprint, snap2.stats.stepsFingerprint)
        XCTAssertEqual(snap2.stats.steps[0].actions.first?.text, "git diff --stat")
        XCTAssertEqual(snap2.stats.steps[1].actions.first?.text, "Demo.swift")
        XCTAssertEqual(snap2.stats.steps[1].actions.first?.kind, .edit)
        XCTAssertEqual(snap2.stats.steps[2].actions.first?.text, "preview page.png")
        XCTAssertEqual(snap2.stats.steps[2].actions.first?.kind, .read)
        XCTAssertEqual(snap2.stats.steps[3].actions.map(\.text), ["search_api", "https://example.com/guide", "qa_worker"])

        let telemetry = TelemetrySnapshot(
            conversationId: snap2.stats.conversationId,
            conversationTitle: "Enrich Test",
            recentConversations: [],
            stats: snap2.stats,
            quotas: [],
            timestampMs: Int64(Date().timeIntervalSince1970 * 1_000)
        )
        let drawer = ComposerStatusBarDrawerEvaluator.evaluate(snapshot: telemetry, preferences: .defaultPreferences)
        let topDeltas = try XCTUnwrap(drawer.contextDiagnostics?.topDeltas)
        XCTAssertEqual(topDeltas.map(\.actionText), ["Demo.swift", "preview page.png", "search_api"])
        XCTAssertEqual(topDeltas.first?.actionDetail, "/workspace/Sources/Demo.swift")
    }

    func testEmptyCommandExecutionDoesNotOverwriteExistingAction() throws {
        let rolloutURL = tempDir.appendingPathComponent("rollout-empty-cmd.jsonl")
        let lines = [
            makeTaskStarted(ts: "2026-12-18T10:00:00.000Z", window: 400_000),
            makeTurnContext(ts: "2026-12-18T10:00:00.100Z", model: "gpt-5-codex"),
            makeCustomExec(ts: "2026-12-18T10:00:01.000Z", input: #"text(await tools.exec_command({cmd:`swift build`}))"#),
            makeUsage(ts: "2026-12-18T10:00:02.000Z", input: 20_000, cached: 10_000, output: 100),
            #"{"timestamp":"2026-12-18T10:00:03.000Z","type":"event_msg","#
                + #""payload":{"type":"item_completed","item":{"type":"CommandExecution"}}}"#,
        ].joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: rolloutURL)

        let parser = CodexRolloutParser(modelCatalog: CodexModelsCatalogReader(codexDir: tempDir))
        let snap = try XCTUnwrap(parser.parseRollout(threadId: "t-empty-cmd", rolloutPath: rolloutURL.path))
        XCTAssertEqual(snap.stats.steps.first?.actions.first?.text, "swift build")
    }
}

private extension CodexToolActionFormatterTests {
    func appendLines(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func makeTaskStarted(ts: String, window: Int) -> String {
        #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"task_started","model_context_window":\#(window)}}"#
    }

    func makeTurnContext(ts: String, model: String) -> String {
        #"{"timestamp":"\#(ts)","type":"turn_context","payload":{"model":"\#(model)","effort":"high"}}"#
    }

    func makeCustomExec(ts: String, input: String) -> String {
        let escaped = input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return #"{"timestamp":"\#(ts)","type":"response_item","payload":{"type":"custom_tool_call","name":"exec","input":"\#(escaped)"}}"#
    }

    func makeUsage(ts: String, input: Int, cached: Int, output: Int) -> String {
        #"{"timestamp":"\#(ts)","type":"token_usage_record","payload":{"model":"gpt-5-codex","usage":"#
            + #"{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"output_tokens":\#(output),"reasoning_output_tokens":0}}}"#
    }

    func makeCommandCompleted(ts: String, cmd: String) -> String {
        let escaped = cmd.replacingOccurrences(of: "\"", with: "\\\"")
        return #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"item_completed","#
            + #""item":{"type":"CommandExecution","parsed_cmd":[{"type":"unknown","cmd":"\#(escaped)"}]}}}"#
    }

    func makeFileChangeCompleted(ts: String, path: String) -> String {
        #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"item_completed","#
            + #""item":{"type":"FileChange","changes":{"\#(path)":{"type":"update"}}}}}"#
    }

    func makeImageViewCompleted(ts: String, path: String) -> String {
        #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"item_completed","#
            + #""item":{"type":"ImageView","path":"\#(path)"}}}"#
    }

    func makeMcpCompleted(ts: String, server: String, tool: String) -> String {
        #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"item_completed","#
            + #""item":{"type":"McpToolCall","server":"\#(server)","tool":"\#(tool)"}}}"#
    }

    func makeExtensionCompleted(ts: String, query: String) -> String {
        #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"item_completed","#
            + #""item":{"type":"Extension","kind":"web.search","query":"\#(query)"}}}"#
    }

    func makeSubAgentCompleted(ts: String, agentPath: String) -> String {
        #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"item_completed","#
            + #""item":{"type":"SubAgentActivity","agent_path":"\#(agentPath)"}}}"#
    }
}
