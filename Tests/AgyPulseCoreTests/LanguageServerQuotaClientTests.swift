import Foundation
import os
import XCTest
@testable import AgyPulseCore

/// 可编程离线命令执行器 Mock
private final class MockCommandRunner: CommandRunning {
    struct State {
        var psOutput: String = ""
        var lsofByPid: [String: String] = [:]
        var psCallCount: Int = 0
    }

    private let lock: OSAllocatedUnfairLock<State>

    init(psOutput: String, lsofByPid: [String: String]) {
        self.lock = OSAllocatedUnfairLock(
            initialState: State(psOutput: psOutput, lsofByPid: lsofByPid)
        )
    }

    func update(psOutput: String, lsofByPid: [String: String]) {
        lock.withLock { state in
            state.psOutput = psOutput
            state.lsofByPid = lsofByPid
        }
    }

    func psCalls() -> Int {
        lock.withLock { $0.psCallCount }
    }

    func run(executablePath: String, arguments: [String]) throws -> String {
        lock.withLock { state in
            if executablePath == "/bin/ps" {
                state.psCallCount += 1
                return state.psOutput
            }
            if executablePath == "/usr/sbin/lsof",
               let pidIdx = arguments.firstIndex(of: "-p"),
               pidIdx + 1 < arguments.count {
                let pid = arguments[pidIdx + 1]
                return state.lsofByPid[pid] ?? ""
            }
            return ""
        }
    }
}

/// 拦截 URLSession 请求的离线测试 URLProtocol
private class MockLSURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) -> (Int, Data)?
    private static let handlerLock = OSAllocatedUnfairLock<Handler?>(initialState: nil)

    static func setHandler(_ handler: @escaping Handler) {
        handlerLock.withLock { $0 = handler }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let handler = Self.handlerLock.withLock { $0 }
        guard let url = request.url, let result = handler?(request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        guard let httpResp = HTTPURLResponse(
            url: url,
            statusCode: result.0,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: httpResp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: result.1)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// LanguageServerQuotaClient 解析、端口自动试探与失联缓存重发现单元测试
final class LanguageServerQuotaClientTests: XCTestCase {
    func testParsePsCandidatesAndLsofPorts() {
        let agyCmd = "/Applications/Antigravity.app/Contents/Resources/bin/language_server "
            + "--standalone --override_ide_name antigravity "
            + "--csrf_token agy-real-token --app_data_dir antigravity"
        let psSample = [
            "  PID ARGS",
            "10200 /bin/zsh -c grep language_server --csrf_token fake",
            "21000 /usr/local/bin/language_server --csrf_token other-ide-token --override_ide_name vscode",
            "25313 \(agyCmd)",
        ].joined(separator: "\n")

        let candidates = LanguageServerQuotaClient.parseLanguageServerCandidates(
            fromPsOutput: psSample
        )
        XCTAssertEqual(candidates.count, 2)
        XCTAssertEqual(candidates[0].pid, 25313)
        XCTAssertEqual(candidates[0].csrfToken, "agy-real-token")
        XCTAssertTrue(candidates[0].isAntigravityPreferred)
        XCTAssertEqual(candidates[1].pid, 21000)

        let lsofSample = """
        COMMAND     PID   USER   FD   TYPE DEVICE SIZE/OFF NODE NAME
        language_ 25313 hangox    7u  IPv4 0x01      0t0  TCP 127.0.0.1:64806 (LISTEN)
        language_ 25313 hangox    8u  IPv4 0x02      0t0  TCP 127.0.0.1:64807 (LISTEN)
        language_ 25313 hangox    9u  IPv4 0x03      0t0  TCP 127.0.0.1:64807 (LISTEN)
        """
        let ports = LanguageServerQuotaClient.parseListeningPorts(fromLsofOutput: lsofSample)
        XCTAssertEqual(ports, [64806, 64807])
    }

    func testPortProbingTTLAndAutomaticRediscoveryOnFailure() async throws {
        let initialPs = "25313 /Applications/Antigravity.app/Contents/Resources/bin/language_server "
            + "--override_ide_name antigravity --csrf_token token-v1"
        let runner = MockCommandRunner(
            psOutput: initialPs,
            lsofByPid: [
                "25313": """
                language_ 25313 hangox 7u IPv4 0x1 0t0 TCP 127.0.0.1:64806 (LISTEN)
                language_ 25313 hangox 8u IPv4 0x2 0t0 TCP 127.0.0.1:64807 (LISTEN)
                """
            ]
        )

        let activePortBox = OSAllocatedUnfairLock(initialState: 64807)
        configureMockQuotaServer(activePortBox: activePortBox)

        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 10_000))
        let client = makeIsolatedClient(runner: runner, clock: clock)

        let firstBuckets = await client.fetchQuotaSummary()
        XCTAssertEqual(firstBuckets.count, 1)
        XCTAssertEqual(firstBuckets[0].id, "gemini-5h")
        XCTAssertEqual(firstBuckets[0].remainingPct, 92.9)
        let ep1 = await client.currentCachedEndpoint()
        XCTAssertEqual(ep1?.baseURL, "http://127.0.0.1:64807")
        XCTAssertEqual(runner.psCalls(), 1)

        // 15s TTL 内命中缓存，不重跑 ps
        clock.withLock { $0 = Date(timeIntervalSince1970: 10_005) }
        _ = await client.fetchQuotaSummary()
        XCTAssertEqual(runner.psCalls(), 1)

        // 模拟进程重启换端口：旧缓存失效后自动重发现新端口 65120
        activePortBox.withLock { $0 = 65120 }
        let restartedPs = "30001 /Applications/Antigravity.app/Contents/Resources/bin/language_server "
            + "--app_data_dir antigravity --csrf_token token-v2"
        runner.update(
            psOutput: restartedPs,
            lsofByPid: [
                "30001": "language_ 30001 hangox 8u IPv4 0x2 0t0 TCP 127.0.0.1:65120 (LISTEN)"
            ]
        )
        clock.withLock { $0 = Date(timeIntervalSince1970: 10_025) }

        let recovered = await client.fetchQuotaSummary()
        XCTAssertEqual(recovered.first?.id, "3p-5h")
        XCTAssertEqual(recovered.first?.remainingPct, 75.4)
        let ep2 = await client.currentCachedEndpoint()
        XCTAssertEqual(ep2?.baseURL, "http://127.0.0.1:65120")
        XCTAssertEqual(runner.psCalls(), 2)
    }

    private func makeIsolatedClient(
        runner: MockCommandRunner,
        clock: OSAllocatedUnfairLock<Date>,
        daemonDirectory: URL? = nil,
        isProcessAlive: @escaping @Sendable (Int) -> Bool = { _ in true }
    ) -> LanguageServerQuotaClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockLSURLProtocol.self]
        let session = URLSession(configuration: config)
        return LanguageServerQuotaClient(
            commandRunner: runner,
            urlSession: session,
            modelCatalog: ModelCatalog(),
            daemonDirectory: daemonDirectory,
            isProcessAlive: isProcessAlive,
            environmentProvider: { [:] },
            nowProvider: { clock.withLock { $0 } }
        )
    }

    func testDaemonDiscoveryJSONFiltersDeadPidsAndPrioritizesLatestLiveHub() async throws {
        let tempDaemonDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-daemon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDaemonDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDaemonDir) }

        let deadJSON = #"{"pid":49948,"httpsPort":49947,"httpPort":49948,"lsVersion":"2.31.2","csrfToken":"dead"}"#
        let liveJSON = #"{"pid":60886,"httpsPort":60885,"httpPort":65120,"lsVersion":"2.34.0","csrfToken":"token-v2"}"#
        try Data(deadJSON.utf8).write(to: tempDaemonDir.appendingPathComponent("hub_49948.json"))
        try Data(liveJSON.utf8).write(to: tempDaemonDir.appendingPathComponent("hub_60886.json"))

        let parsed = LanguageServerQuotaClient.parseDaemonDiscoveryJSON(Data(liveJSON.utf8))
        XCTAssertEqual(parsed?.pid, 60886)
        XCTAssertEqual(parsed?.httpPort, 65120)
        XCTAssertEqual(parsed?.lsVersion, "2.34.0")

        let activePortBox = OSAllocatedUnfairLock(initialState: 65120)
        configureMockQuotaServer(activePortBox: activePortBox)
        let runner = MockCommandRunner(psOutput: "", lsofByPid: [:])
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 20_000))
        let client = makeIsolatedClient(
            runner: runner,
            clock: clock,
            daemonDirectory: tempDaemonDir,
            isProcessAlive: { $0 == 60886 }
        )

        let buckets = await client.fetchQuotaSummary()
        XCTAssertEqual(buckets.first?.id, "3p-5h")
        XCTAssertEqual(buckets.first?.remainingPct, 75.4)
        XCTAssertEqual(runner.psCalls(), 0)
        // 空初始目录时动态注入前应安全回退为 Model #<id>
        XCTAssertFalse(ModelCatalog().hasKnownLabel(for: 1535))
        XCTAssertEqual(ModelCatalog().label(for: 1535), "Model #1535")
    }

    private func configureMockQuotaServer(activePortBox: OSAllocatedUnfairLock<Int>) {
        MockLSURLProtocol.setHandler { req in
            guard let url = req.url, let port = url.port else { return nil }
            let csrf = req.value(forHTTPHeaderField: "x-codeium-csrf-token")
            let activePort = activePortBox.withLock { $0 }
            if port == 64806 {
                return (400, Data("Client sent an HTTP request to an HTTPS server.".utf8))
            }
            guard port == activePort else { return nil }
            if port == 64807 && csrf == "token-v1" {
                let json = #"{"response":{"groups":[{"displayName":"Gemini Models","#
                    + #""buckets":[{"bucketId":"gemini-5h","window":"5h","#
                    + #""remainingFraction":0.9286,"resetTime":"2026-11-19T18:00:00Z"}]}]}}"#
                return (200, Data(json.utf8))
            }
            if port == 65120 && csrf == "token-v2" {
                let json = #"{"response":{"groups":[{"displayName":"Claude Models","#
                    + #""buckets":[{"bucketId":"3p-5h","window":"5h","#
                    + #""remainingFraction":0.754,"resetTime":"2026-11-19T20:00:00Z"}]}]}}"#
                return (200, Data(json.utf8))
            }
            return (401, Data("unauthorized".utf8))
        }
    }
}
