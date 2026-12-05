import Foundation
import XCTest
@testable import AgyPulseCore

/// Codex CLI 模型发现排序、路径探测、无痕参数、JSONL 解析与端到端调用单元测试
final class SessionRecapCodexTests: XCTestCase {
    func testParseModelsCacheFiltersHiddenAndRanksLowestCostFirst() throws {
        let jsonObject: [String: Any] = ["models": [
            ["slug": "gpt-5.3-codex-max", "display_name": "GPT-5.3 Codex Max", "visibility": "list",
             "priority": 1, "description": "Our most capable model for complex coding."],
            ["slug": "gpt-5.3-codex", "display_name": "GPT-5.3 Codex", "visibility": "list",
             "priority": 2, "description": "Fast, go-to model for coding and everyday work."],
            ["slug": "codex-hidden-model", "display_name": "Hidden Model", "visibility": "hide",
             "priority": 0, "description": "Mini model but hidden."],
            ["slug": "codex-auto-review", "display_name": "Codex Auto Review", "visibility": "list",
             "priority": 0, "description": "Internal review helper."],
            ["slug": "codex-economy-legacy", "display_name": "Codex Economy Legacy", "visibility": "list",
             "priority": 8, "description": "Legacy fast model for simpler tasks."],
            ["slug": "codex-economy-latest", "display_name": "Codex Economy Latest", "visibility": "list",
             "priority": 5, "description": "Fast and affordable model for easier tasks."],
            ["slug": "gpt-5.1-codex-mini", "display_name": "GPT-5.1 Codex Mini", "visibility": "list",
             "priority": 6, "description": "Compact mini model for quick edits."],
        ]]
        let data = try JSONSerialization.data(withJSONObject: jsonObject)
        let parsed = SessionRecapCodexSupport.parseModelsCacheData(data)

        XCTAssertEqual(parsed.map(\.id), [
            "gpt-5.1-codex-mini", "codex-economy-latest", "codex-economy-legacy", "gpt-5.3-codex", "gpt-5.3-codex-max",
        ])
        XCTAssertEqual(SessionRecapCodexSupport.recommendedLowestCostModelId(in: parsed), "gpt-5.1-codex-mini")
        XCTAssertFalse(parsed.contains { $0.id == "codex-hidden-model" || $0.id == "codex-auto-review" })
    }

    func testBuildArgumentsAndParseJSONLOutput() {
        let args = SessionRecapCodexSupport.buildCodexArguments(
            prompt: "请总结这个会话",
            model: "gpt-5.4-mini",
            workingDirectory: "/tmp/agypulse-codex-empty"
        )
        XCTAssertEqual(args.first, "exec")
        XCTAssertTrue(args.contains("--ephemeral"))
        XCTAssertTrue(args.contains("--skip-git-repo-check"))
        XCTAssertTrue(args.contains("--ignore-user-config"))
        XCTAssertTrue(args.contains("read-only"))
        XCTAssertTrue(args.contains("gpt-5.4-mini"))
        XCTAssertTrue(args.contains(#"model_reasoning_effort="low""#))
        XCTAssertTrue(args.contains("--json"))
        XCTAssertEqual(args.last, "请总结这个会话")

        let rawJSONL = [
            "warning: Untrusted project-local configuration is disabled.",
            #"{"type":"thread.started","thread_id":"01a245b1"}"#,
            "2026-12-05T10:12:58Z ERROR codex_api: failed to connect to WebSocket",
            #"{"type":"item.completed","item":{"id":"item_0","type":"error","message":"Falling back to HTTPS"}}"#,
            #"{"type":"item.completed","item":{"id":"item_1","type":"agent_message","text":"**总结：** 已完成 Codex CLI 集成。\n下一步运行单测。"}}"#,
            #"{"type":"turn.completed","usage":{"input_tokens":21571,"output_tokens":24}}"#,
        ].joined(separator: "\n")

        let parsed = SessionRecapCodexSupport.parseCodexExecJSONLOutput(rawJSONL)
        XCTAssertEqual(parsed.text, "**总结：** 已完成 Codex CLI 集成。\n下一步运行单测。")
        XCTAssertEqual(parsed.inputTokens, 21_571)
        XCTAssertEqual(parsed.outputTokens, 24)
        XCTAssertEqual(SessionRecapGenerator.sanitizeRecapOutput(parsed.text), "已完成 Codex CLI 集成。 下一步运行单测。")

        let plainFallback = SessionRecapCodexSupport.parseCodexExecJSONLOutput("纯文本摘要")
        XCTAssertEqual(plainFallback.text, "纯文本摘要")
        XCTAssertNil(plainFallback.inputTokens)
    }

    func testResolveCodexExecutablePathSupportsConfiguredAndLatestNvm() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-path-\(UUID().uuidString)", isDirectory: true)
        let nvmOld = tmpRoot.appendingPathComponent(".nvm/versions/node/v20.11.0/bin", isDirectory: true)
        let nvmNew = tmpRoot.appendingPathComponent(".nvm/versions/node/v22.22.2/bin", isDirectory: true)
        let customBin = tmpRoot.appendingPathComponent("custom/codex", isDirectory: false)
        try FileManager.default.createDirectory(at: nvmOld, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: nvmNew, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: customBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.trashItem(at: tmpRoot, resultingItemURL: nil) }

        let oldExec = nvmOld.appendingPathComponent("codex")
        let newExec = nvmNew.appendingPathComponent("codex")
        for url in [oldExec, newExec, customBin] {
            try Data("#!/bin/sh\necho ok\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }

        let detected = SessionRecapCodexSupport.resolveCodexExecutablePath(
            configuredPath: "",
            homeDirectory: tmpRoot.path,
            environmentPath: ""
        )
        XCTAssertEqual(detected, newExec.path)

        let explicit = SessionRecapCodexSupport.resolveCodexExecutablePath(
            configuredPath: "  \(customBin.path)  ",
            homeDirectory: tmpRoot.path,
            environmentPath: ""
        )
        XCTAssertEqual(explicit, customBin.path)
    }

    func testExecuteCodexEndToEndWithStubAndAutoModelFallback() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-stub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.trashItem(at: tmpDir, resultingItemURL: nil) }

        let stubURL = tmpDir.appendingPathComponent("codex")
        let argsLogURL = tmpDir.appendingPathComponent("args.txt")
        let stubScript = """
        #!/bin/sh
        printf '%s\n' "$@" > "\(argsLogURL.path)"
        echo '{"type":"item.completed","item":{"id":"i1","type":"agent_message","text":"已完成双机部署，下一步验证设置面板。"}}'
        echo '{"type":"turn.completed","usage":{"input_tokens":12000,"output_tokens":18}}'
        """
        try Data(stubScript.utf8).write(to: stubURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stubURL.path)

        let available = [
            RecapModelOption(id: "gpt-5.4-mini", displayName: "GPT-5.4 Mini"),
            RecapModelOption(id: "gpt-5.3-codex", displayName: "GPT-5.3 Codex"),
        ]
        let prefs = SessionRecapPreferences(
            engineMode: .codexCLI,
            codexCLIPath: stubURL.path,
            codexModel: "retired-codex-model"
        )
        let result = try await SessionRecapCodexSupport.execute(
            prompt: "汇总最近状态",
            preferences: prefs,
            availableModels: available,
            gate: AgySubprocessConcurrencyGate()
        )
        XCTAssertEqual(result.summary, "已完成双机部署，下一步验证设置面板。")
        XCTAssertEqual(result.usedModelId, "gpt-5.4-mini")
        XCTAssertEqual(result.engineLabel, "codex:gpt-5.4-mini")
        XCTAssertEqual(result.fallbackFromModelId, "retired-codex-model")
        XCTAssertEqual(result.retiredPrimaryModelId, "retired-codex-model")

        let recordedArgs = try String(contentsOf: argsLogURL, encoding: .utf8)
        XCTAssertTrue(recordedArgs.contains("--ephemeral"))
        XCTAssertTrue(recordedArgs.contains("gpt-5.4-mini"))

        let connResult = await SessionRecapGenerator.testConnection(
            preferences: prefs,
            apiKey: "",
            availableCodexModels: available
        )
        switch connResult {
        case .success(let message):
            XCTAssertTrue(message.contains("gpt-5.4-mini"))
        case .failure(let error):
            XCTFail("期望连通测试成功，实际失败：\(error.localizedDescription)")
        }
    }

    func testPreferencesBackwardCompatibilityWithCodexFields() throws {
        let suiteName = "com.agypulse.recap.codex.prefs.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SessionRecapPreferencesStore(userDefaults: defaults)
        let legacyJSON = #"{"isEnabled":true,"engineMode":"antigravityCLI"}"#
        defaults.set(Data(legacyJSON.utf8), forKey: SessionRecapPreferencesStore.defaultStorageKey)
        let migrated = store.load()
        XCTAssertEqual(migrated.codexCLIPath, "")
        XCTAssertEqual(migrated.codexModel, SessionRecapPreferences.defaultCodexModel)

        let custom = SessionRecapPreferences(
            engineMode: .codexCLI,
            codexCLIPath: "/custom/codex",
            codexModel: "gpt-5.4-mini"
        )
        store.save(custom)
        let loaded = store.load()
        XCTAssertEqual(loaded.engineMode, .codexCLI)
        XCTAssertEqual(loaded.codexCLIPath, "/custom/codex")
        XCTAssertEqual(loaded.codexModel, "gpt-5.4-mini")
    }
}
