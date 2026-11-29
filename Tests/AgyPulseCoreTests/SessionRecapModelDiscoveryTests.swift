import Foundation
import os
import XCTest
@testable import AgyPulseCore

/// Recap 模型自动发现、列表解析、缓存与 `--effort` 参数构造单元测试
final class SessionRecapModelDiscoveryTests: XCTestCase {
    func testParseAgyModelsOutputHandlesTabsSpinnerAnsiFallbacksAndDedup() {
        let esc = "\u{1B}"
        let raw = [
            "",
            "\r⠋ Fetching available models...\r⠙ Fetching available models...\rgemini-2.5-flash-low\tGemini 2.5 Flash (Low)",
            "\(esc)[32mgemini-2.5-pro-medium\(esc)[0m\tGemini 2.5 Pro (Medium)",
            "claude-sonnet-4-low    Claude Sonnet 4 (Low)",
            "gemini-2.5-flash-low\tGemini 2.5 Flash (Duplicate)",
            "Usage: agy models [flags]",
            "Error: failed to fetch",
            "Available models:",
            "invalid line with spaces\tShould Ignore",
        ].joined(separator: "\n")

        let parsed = SessionRecapModelDiscovery.parseAgyModelsOutput(raw)
        XCTAssertEqual(
            parsed,
            [
                RecapModelOption(id: "gemini-2.5-flash-low", displayName: "Gemini 2.5 Flash (Low)"),
                RecapModelOption(id: "gemini-2.5-pro-medium", displayName: "Gemini 2.5 Pro (Medium)"),
                RecapModelOption(id: "claude-sonnet-4-low", displayName: "Claude Sonnet 4 (Low)"),
            ]
        )
    }

    func testResolvedAgyModelsFallsBackToBuiltinAndPreservesLegacySelection() {
        // 空缓存时回退内置列表并按经济梯队排序，且空白选中映射至默认推荐模型
        let fallbackOptions = SessionRecapModelDiscovery.resolvedAgyModels(
            cached: [],
            selectedModelId: "   "
        )
        XCTAssertEqual(fallbackOptions.first?.id, SessionRecapPreferences.defaultAgyModel)
        XCTAssertEqual(
            fallbackOptions,
            SessionRecapModelOrchestrator.sortModelsForDisplay(SessionRecapModelDiscovery.builtinAgyModels)
        )
        XCTAssertTrue(fallbackOptions.contains { $0.id == SessionRecapPreferences.defaultAgyModel })

        // 有缓存时优先使用缓存，并把不在列表里的历史自定义模型补到末尾防止 Picker 失配
        let cached = [
            RecapModelOption(id: "gemini-2.5-flash-low", displayName: "Gemini 2.5 Flash (Low)"),
        ]
        let preserved = SessionRecapModelDiscovery.resolvedAgyModels(
            cached: cached,
            selectedModelId: "custom-legacy-model"
        )
        XCTAssertEqual(
            preserved,
            [
                RecapModelOption(id: "gemini-2.5-flash-low", displayName: "Gemini 2.5 Flash (Low)"),
                RecapModelOption(id: "custom-legacy-model", displayName: "custom-legacy-model"),
            ]
        )
    }

    func testModelCacheStoreRoundTripAndClear() throws {
        let suiteName = "com.agypulse.recap.models.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SessionRecapModelCacheStore(userDefaults: defaults)
        XCTAssertEqual(store.loadAgyModels(), [])

        let items = [
            RecapModelOption(id: "gemini-2.5-flash-low", displayName: "Gemini 2.5 Flash (Low)"),
            RecapModelOption(id: "gemini-2.5-flash-low", displayName: "Duplicate"),
            RecapModelOption(id: "claude-sonnet-4-low", displayName: "Claude Sonnet 4 (Low)"),
        ]
        store.saveAgyModels(items)
        XCTAssertEqual(
            store.loadAgyModels(),
            [
                RecapModelOption(id: "gemini-2.5-flash-low", displayName: "Gemini 2.5 Flash (Low)"),
                RecapModelOption(id: "claude-sonnet-4-low", displayName: "Claude Sonnet 4 (Low)"),
            ]
        )

        store.clearAgyModels()
        XCTAssertEqual(store.loadAgyModels(), [])
    }

    func testNormalizeOpenAIModelsURL() {
        XCTAssertEqual(
            SessionRecapModelDiscovery.normalizeOpenAIModelsURL("https://api.example.com/")?.absoluteString,
            "https://api.example.com/v1/models"
        )
        XCTAssertEqual(
            SessionRecapModelDiscovery.normalizeOpenAIModelsURL("https://api.example.com/v1")?.absoluteString,
            "https://api.example.com/v1/models"
        )
        XCTAssertEqual(
            SessionRecapModelDiscovery.normalizeOpenAIModelsURL("https://api.example.com/v1beta/")?.absoluteString,
            "https://api.example.com/v1beta/models"
        )
        XCTAssertEqual(
            SessionRecapModelDiscovery.normalizeOpenAIModelsURL("https://api.example.com/v1/chat/completions")?.absoluteString,
            "https://api.example.com/v1/models"
        )
        XCTAssertEqual(
            SessionRecapModelDiscovery.normalizeOpenAIModelsURL("http://127.0.0.1:11434/v1/models")?.absoluteString,
            "http://127.0.0.1:11434/v1/models"
        )
        XCTAssertNil(SessionRecapModelDiscovery.normalizeOpenAIModelsURL("   "))
        XCTAssertNil(SessionRecapModelDiscovery.normalizeOpenAIModelsURL("ftp://bad.host"))
    }

    func testParseOpenAIModelsResponseVariantsAndFallback() {
        // 标准 OpenAI { "data": [ { "id": ... } ] }
        let standardJSON = Data(#"{"data":[{"id":"gpt-4o-mini"},{"id":"deepseek-chat"},{"id":"gpt-4o-mini"}]}"#.utf8)
        XCTAssertEqual(
            SessionRecapModelDiscovery.parseOpenAIModelsResponse(standardJSON).map(\.id),
            ["deepseek-chat", "gpt-4o-mini"]
        )

        // 兼容 { "models": [...] }
        let modelsKeyJSON = Data(#"{"models":[{"id":"qwen2.5-7b"},{"model":"llama3.2"}]}"#.utf8)
        XCTAssertEqual(
            SessionRecapModelDiscovery.parseOpenAIModelsResponse(modelsKeyJSON).map(\.id),
            ["llama3.2", "qwen2.5-7b"]
        )

        // 兼容顶层数组
        let arrayJSON = Data(#"[{"id":"z-model"},{"id":"a-model"}]"#.utf8)
        XCTAssertEqual(
            SessionRecapModelDiscovery.parseOpenAIModelsResponse(arrayJSON).map(\.id),
            ["a-model", "z-model"]
        )

        // 兼容字符串数组
        let stringArrayJSON = Data(#"["model-b","model-a"]"#.utf8)
        XCTAssertEqual(
            SessionRecapModelDiscovery.parseOpenAIModelsResponse(stringArrayJSON).map(\.id),
            ["model-a", "model-b"]
        )

        // 坏 JSON 返回空列表
        XCTAssertEqual(SessionRecapModelDiscovery.parseOpenAIModelsResponse(Data("not-json".utf8)), [])
    }

    func testBuildAgyArgumentsRespectsExplicitEffortSuffix() {
        XCTAssertTrue(SessionRecapGenerator.modelHasExplicitEffortSuffix("gemini-2.5-flash-low"))
        XCTAssertTrue(SessionRecapGenerator.modelHasExplicitEffortSuffix("gemini-2.5-pro-xhigh"))
        XCTAssertTrue(SessionRecapGenerator.modelHasExplicitEffortSuffix("claude-sonnet-4-medium"))
        XCTAssertTrue(SessionRecapGenerator.modelHasExplicitEffortSuffix("custom-high"))
        XCTAssertTrue(SessionRecapGenerator.modelHasExplicitEffortSuffix("custom-max"))
        XCTAssertFalse(SessionRecapGenerator.modelHasExplicitEffortSuffix("gemini-pro-orchestrator"))

        let withSuffixArgs = SessionRecapGenerator.buildAgyArguments(
            prompt: "总结",
            model: "gemini-2.5-flash-high"
        )
        XCTAssertFalse(withSuffixArgs.contains("--effort"))
        XCTAssertEqual(withSuffixArgs.prefix(4), ["-p", "总结", "--model", "gemini-2.5-flash-high"])

        let withoutSuffixArgs = SessionRecapGenerator.buildAgyArguments(
            prompt: "总结",
            model: "gemini-pro-orchestrator"
        )
        XCTAssertTrue(withoutSuffixArgs.contains("--effort"))
        XCTAssertEqual(
            withoutSuffixArgs,
            [
                "-p", "总结",
                "--model", "gemini-pro-orchestrator",
                "--effort", "low",
                "--disable-slash-commands",
                "--settings", #"{"notifications":false,"statusLine":{"enabled":false}}"#,
                "--output-format", "json",
                "--log-file", "/dev/null",
                "--print-timeout", "25s",
            ]
        )
    }

    func testFetchOpenAIModelsWithAndWithoutAPIKeyAndErrorHandling() async throws {
        defer { MockModelURLProtocol.reset() }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockModelURLProtocol.self]
        let session = URLSession(configuration: config)

        // 带 API Key 正常返回 200
        MockModelURLProtocol.setHandler { request in
            let url = try XCTUnwrap(request.url)
            let response = try XCTUnwrap(
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
            )
            let body = Data(#"{"data":[{"id":"gpt-4o-mini"},{"id":"claude-haiku"}]}"#.utf8)
            return (response, body)
        }

        let modelsWithKey = try await SessionRecapModelDiscovery.fetchOpenAIModels(
            baseURL: "https://api.example.com/v1/chat/completions",
            apiKey: "sk-test-token",
            urlSession: session
        )
        XCTAssertEqual(modelsWithKey.map(\.id), ["claude-haiku", "gpt-4o-mini"])
        let firstReq = try XCTUnwrap(MockModelURLProtocol.capturedRequests().last)
        XCTAssertEqual(firstReq.httpMethod, "GET")
        XCTAssertEqual(firstReq.url?.absoluteString, "https://api.example.com/v1/models")
        XCTAssertEqual(firstReq.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test-token")

        // 无 API Key（如本地 Ollama）不应附加 Authorization 请求头
        let modelsNoKey = try await SessionRecapModelDiscovery.fetchOpenAIModels(
            baseURL: "http://127.0.0.1:11434",
            apiKey: "   ",
            urlSession: session
        )
        XCTAssertEqual(modelsNoKey.map(\.id), ["claude-haiku", "gpt-4o-mini"])
        let secondReq = try XCTUnwrap(MockModelURLProtocol.capturedRequests().last)
        XCTAssertEqual(secondReq.url?.absoluteString, "http://127.0.0.1:11434/v1/models")
        XCTAssertNil(secondReq.value(forHTTPHeaderField: "Authorization"))

        // 404 时抛出 networkFailure("HTTP 404")
        MockModelURLProtocol.setHandler { request in
            let url = try XCTUnwrap(request.url)
            let response = try XCTUnwrap(
                HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)
            )
            return (response, Data())
        }
        do {
            _ = try await SessionRecapModelDiscovery.fetchOpenAIModels(
                baseURL: "https://api.example.com",
                apiKey: "sk-test",
                urlSession: session
            )
            XCTFail("期望 HTTP 404 时抛出 networkFailure")
        } catch let error as SessionRecapError {
            XCTAssertEqual(error, .networkFailure("HTTP 404"))
        }
    }

    func testFetchAgyModelsExecutesSubprocessAndParsesStdout() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-mock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.trashItem(at: tmpDir, resultingItemURL: nil) }

        let scriptURL = tmpDir.appendingPathComponent("agy")
        let script = """
        #!/bin/sh
        if [ "$1" = "--log-file" ] && [ "$2" = "/dev/null" ] && [ "$3" = "models" ]; then
          printf "gemini-2.5-flash-low\\tGemini 2.5 Flash (Low)\\n"
          printf "gemini-2.5-pro-medium\\tGemini 2.5 Pro (Medium)\\n"
          exit 0
        fi
        exit 1
        """
        try Data(script.utf8).write(to: scriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let models = try await SessionRecapModelDiscovery.fetchAgyModels(configuredPath: scriptURL.path)
        XCTAssertEqual(
            models,
            [
                RecapModelOption(id: "gemini-2.5-flash-low", displayName: "Gemini 2.5 Flash (Low)"),
                RecapModelOption(id: "gemini-2.5-pro-medium", displayName: "Gemini 2.5 Pro (Medium)"),
            ]
        )
    }
}

private final class MockModelURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    private struct State {
        var handler: Handler?
        var requests: [URLRequest] = []
    }

    private static let stateLock = OSAllocatedUnfairLock(initialState: State())

    static func setHandler(_ handler: @escaping Handler) {
        stateLock.withLock { $0.handler = handler }
    }

    static func capturedRequests() -> [URLRequest] {
        stateLock.withLock { $0.requests }
    }

    static func reset() {
        stateLock.withLock {
            $0.handler = nil
            $0.requests.removeAll()
        }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let currentRequest = request
        Self.stateLock.withLock { $0.requests.append(currentRequest) }
        guard let handler = Self.stateLock.withLock({ $0.handler }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(currentRequest)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
