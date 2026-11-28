import Foundation
import os
import SQLite3
import XCTest
@testable import AgyPulseCore

private final class SlowQuotaCommandRunner: CommandRunning {
    func run(executablePath: String, arguments: [String]) throws -> String {
        if executablePath == "/bin/ps" {
            return "99123 /Applications/Antigravity.app/Contents/Resources/bin/language_server "
                + "--override_ide_name antigravity --csrf_token slow_tok"
        }
        if executablePath == "/usr/sbin/lsof", arguments.contains("99123") {
            return "language_ 99123 hangox 10u IPv4 0x1 0t0 TCP 127.0.0.1:49221 (LISTEN)"
        }
        return ""
    }
}

private struct UncheckedURLResponder: @unchecked Sendable {
    let client: (any URLProtocolClient)?
    let urlProtocol: URLProtocol
}

private final class SlowQuotaURLProtocol: URLProtocol {
    static let delaySecLock = OSAllocatedUnfairLock<TimeInterval>(initialState: 0.35)

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let delay = Self.delaySecLock.withLock { $0 }
        let reqURL = request.url ?? URL(string: "http://127.0.0.1:49221")!
        let isQuota = reqURL.path.contains("RetrieveUserQuotaSummary")
        let quotaJSON = #"{"response":{"groups":[{"displayName":"Gemini Models","#
            + #""buckets":[{"bucketId":"gemini-5h","window":"5h","remainingFraction":0.88,"resetTime":"2026-11-22T18:00:00Z"}]}]}}"#
        let bodyText = isQuota
            ? quotaJSON
            : #"{"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[]}}}"#
        let payload = bodyText.data(using: .utf8) ?? Data()
        let sender = UncheckedURLResponder(client: client, urlProtocol: self)

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay) {
            if let httpResp = HTTPURLResponse(
                url: reqURL,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            ) {
                sender.client?.urlProtocol(sender.urlProtocol, didReceive: httpResp, cacheStoragePolicy: .notAllowed)
                sender.client?.urlProtocol(sender.urlProtocol, didLoad: payload)
            }
            sender.client?.urlProtocolDidFinishLoading(sender.urlProtocol)
        }
    }

    override func stopLoading() {}
}

/// 方案 A（FSEvents 文件实时监听）与方案 B（主路径配额 RPC 解耦、切列表无 TTL 延迟）单元测试
final class RealtimeTelemetryAccelerationTests: XCTestCase {
    func testFileWatcherClassifiesRelevantAndIgnoredPaths() {
        let root = "/Users/tester/.gemini/antigravity"

        XCTAssertEqual(
            AntigravityStateFileWatcher.classifyChange(
                atPath: "\(root)/annotations/51a902b2-3f62-48f5-95e1-3161e78a21c1.pbtxt",
                antigravityDirPath: root
            ),
            .annotation
        )
        XCTAssertEqual(
            AntigravityStateFileWatcher.classifyChange(
                atPath: "\(root)/conversations/51a902b2-3f62-48f5-95e1-3161e78a21c1.db-wal",
                antigravityDirPath: root
            ),
            .conversationDB
        )
        XCTAssertEqual(
            AntigravityStateFileWatcher.classifyChange(
                atPath: "\(root)/antigravity_state.pbtxt",
                antigravityDirPath: root
            ),
            .preselectedModel
        )
        XCTAssertEqual(
            AntigravityStateFileWatcher.classifyChange(
                atPath: "\(root)/conversation_summaries.db-wal",
                antigravityDirPath: root
            ),
            .summary
        )

        // 忽略高频无关目录与非法 ID 文件，防止 FSEvents 空转刷新
        XCTAssertEqual(
            AntigravityStateFileWatcher.classifyChange(atPath: "\(root)/cache/blob.bin", antigravityDirPath: root),
            []
        )
        XCTAssertEqual(
            AntigravityStateFileWatcher.classifyChange(atPath: "\(root)/brain/id/log.md", antigravityDirPath: root),
            []
        )
        XCTAssertEqual(
            AntigravityStateFileWatcher.classifyChange(
                atPath: "\(root)/annotations/bad id with space.pbtxt",
                antigravityDirPath: root
            ),
            []
        )
    }

    func testFileWatcherEmitsDebouncedCallbackOnRealFileWrite() throws {
        let tmpRoot = try createTempAntigravityDir()
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let receivedLock = OSAllocatedUnfairLock<AntigravityFileChangeKind>(initialState: [])
        let expectCallback = expectation(description: "收到合并后的 FSEvents 回调")
        expectCallback.assertForOverFulfill = false

        let watcher = AntigravityStateFileWatcher(antigravityDir: tmpRoot, debounceInterval: 0.03) { kinds in
            let current = receivedLock.withLock { state -> AntigravityFileChangeKind in
                state.formUnion(kinds)
                return state
            }
            if current.contains(.annotation) && current.contains(.conversationDB) {
                expectCallback.fulfill()
            }
        }
        watcher.start()
        defer { watcher.stop() }

        let annFile = tmpRoot.appendingPathComponent("annotations/conv-1111.pbtxt")
        let walFile = tmpRoot.appendingPathComponent("conversations/conv-1111.db-wal")
        try #"title:"测试会话" last_user_view_time:{seconds:1795000000}"#.write(
            to: annFile,
            atomically: true,
            encoding: .utf8
        )
        try Data([0x01, 0x02]).write(to: walFile)

        wait(for: [expectCallback], timeout: 2.0)
        let finalKinds = receivedLock.withLock { $0 }
        XCTAssertTrue(finalKinds.contains(.annotation))
        XCTAssertTrue(finalKinds.contains(.conversationDB))
    }

    func testTelemetryServiceNonBlockingHotPathReturnsWithoutWaitingForSlowQuotaRPC() async throws {
        let tmpRoot = try createTempAntigravityDir()
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        try createMinimalConversationDB(at: tmpRoot.appendingPathComponent("conversations/conv-alpha.db"))
        try #"title:"会话 Alpha" last_user_view_time:{seconds:1795000100}"#.write(
            to: tmpRoot.appendingPathComponent("annotations/conv-alpha.pbtxt"),
            atomically: true,
            encoding: .utf8
        )

        let service = makeSlowQuotaTelemetryService(antigravityDir: tmpRoot)
        let quotaExpectation = expectation(description: "后台异步配额回调就绪")
        service.setBackgroundQuotaRefreshedHandler { buckets in
            if !buckets.isEmpty {
                quotaExpectation.fulfill()
            }
        }

        let startTs = ContinuousClock.now
        let snapshot = await service.fetchSnapshot(waitForRemoteQuota: false, forceRefreshRecentList: true)
        let elapsed = startTs.duration(to: .now)

        XCTAssertEqual(snapshot.conversationId, "conv-alpha")
        XCTAssertEqual(snapshot.conversationTitle, "会话 Alpha")
        // 绝不能被 450ms 的远端配额 RPC 阻塞
        XCTAssertLessThan(elapsed, .milliseconds(180))
        XCTAssertTrue(snapshot.quotas.isEmpty)

        // 5s 缓存期内新增 conv-beta，forceRefreshRecentList: true 应立即可见
        try createMinimalConversationDB(at: tmpRoot.appendingPathComponent("conversations/conv-beta.db"))
        try #"title:"会话 Beta" last_user_view_time:{seconds:1795000200}"#.write(
            to: tmpRoot.appendingPathComponent("annotations/conv-beta.pbtxt"),
            atomically: true,
            encoding: .utf8
        )
        let switched = await service.fetchSnapshot(waitForRemoteQuota: false, forceRefreshRecentList: true)
        XCTAssertEqual(switched.conversationId, "conv-beta")
        XCTAssertTrue(switched.recentConversations.contains(where: { $0.id == "conv-beta" }))

        await fulfillment(of: [quotaExpectation], timeout: 2.0)
    }

    private func createTempAntigravityDir() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-realtime-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("annotations"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("conversations"),
            withIntermediateDirectories: true
        )
        return root
    }

    private func createMinimalConversationDB(at dbURL: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let db else {
            throw NSError(domain: "TestSQLite", code: 1)
        }
        defer { sqlite3_close(db) }
        let sql = "CREATE TABLE IF NOT EXISTS steps ("
            + "idx INTEGER PRIMARY KEY, step_type INTEGER, status INTEGER, metadata BLOB, step_payload BLOB);"
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func makeSlowQuotaTelemetryService(antigravityDir: URL) -> TelemetryService {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SlowQuotaURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = LanguageServerQuotaClient(
            commandRunner: SlowQuotaCommandRunner(),
            urlSession: session,
            environmentProvider: { [:] }
        )
        return TelemetryService(antigravityDir: antigravityDir, quotaClient: client)
    }
}
