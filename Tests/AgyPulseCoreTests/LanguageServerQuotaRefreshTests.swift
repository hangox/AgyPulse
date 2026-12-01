import Foundation
import os
import XCTest
@testable import AgyPulseCore

private final class NoopCommandRunner: CommandRunning {
    func run(executablePath: String, arguments: [String]) throws -> String { "" }
}

/// 隔离的配额刷新测试 URLProtocol（避免与其它测试套件静态状态串扰）
private class MockRefreshURLProtocol: URLProtocol {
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

private func makeQuotaResponseJSON(
    pctFraction: Double,
    resetTime: String,
    group: String = "Gemini Models",
    id: String = "gemini-5h"
) -> Data {
    let json = #"{"response":{"groups":[{"displayName":"\#(group)","#
        + #""buckets":[{"bucketId":"\#(id)","window":"5h","#
        + #""remainingFraction":\#(pctFraction),"resetTime":"\#(resetTime)"}]}]}}"#
    return Data(json.utf8)
}

/// 配额刷新、daemon 端点漂移、重置边界冷却与 GetUserStatus 交叉回补单测
final class LanguageServerQuotaRefreshTests: XCTestCase {
    private func makeClient(
        daemonDir: URL,
        clock: OSAllocatedUnfairLock<Date>,
        livePids: Set<Int>
    ) -> LanguageServerQuotaClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockRefreshURLProtocol.self]
        return LanguageServerQuotaClient(
            commandRunner: NoopCommandRunner(),
            urlSession: URLSession(configuration: config),
            modelCatalog: ModelCatalog(),
            daemonDirectory: daemonDir,
            isProcessAlive: { livePids.contains($0) },
            environmentProvider: { [:] },
            nowProvider: { clock.withLock { $0 } }
        )
    }

    private func writeDaemonJSON(
        dir: URL,
        pid: Int,
        port: Int,
        token: String,
        mtime: Date
    ) throws {
        let json = #"{"pid":\#(pid),"httpsPort":\#(port - 1),"httpPort":\#(port),"lsVersion":"2.36.0","csrfToken":"\#(token)"}"#
        let url = dir.appendingPathComponent("hub_\(port).json")
        try Data(json.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
    }

    func testDaemonDriftSwitchesEndpointEvenWhenOldPortStillReturns200() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agypulse-drift-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Date(timeIntervalSince1970: 1_796_100_000)
        try writeDaemonJSON(dir: dir, pid: 101, port: 61001, token: "tok-a", mtime: now)
        let futureReset = "2026-12-01T19:00:00Z"

        MockRefreshURLProtocol.setHandler { req in
            guard let port = req.url?.port else { return nil }
            let csrf = req.value(forHTTPHeaderField: "x-codeium-csrf-token")
            if port == 61001 && csrf == "tok-a" {
                return (200, makeQuotaResponseJSON(pctFraction: 0.445, resetTime: futureReset))
            }
            if port == 61002 && csrf == "tok-b" {
                return (200, makeQuotaResponseJSON(pctFraction: 1.0, resetTime: futureReset))
            }
            return (401, Data())
        }

        let clock = OSAllocatedUnfairLock(initialState: now)
        let client = makeClient(daemonDir: dir, clock: clock, livePids: [101, 102])
        let first = await client.fetchQuotaSummary()
        XCTAssertEqual(first.first?.remainingPct, 44.5)

        // 写入新 hub（旧端口 61001 仍返回 200），强制刷新和 TTL 到期普通刷新都应切往 61002
        try writeDaemonJSON(dir: dir, pid: 102, port: 61002, token: "tok-b", mtime: now.addingTimeInterval(2))
        let forced = await client.fetchQuotaSummary(forceRefresh: true)
        XCTAssertEqual(forced.first?.remainingPct, 100.0)
        let endpoint = await client.currentCachedEndpoint()
        XCTAssertEqual(endpoint?.baseURL, "http://127.0.0.1:61002")
    }

    func testForceRefreshBypasses15SecondTTLAndIncrementsRevision() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agypulse-force-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Date(timeIntervalSince1970: 1_796_100_000)
        try writeDaemonJSON(dir: dir, pid: 201, port: 62001, token: "tok", mtime: now)
        let fractionBox = OSAllocatedUnfairLock(initialState: 0.445)

        MockRefreshURLProtocol.setHandler { req in
            guard req.url?.port == 62001 else { return nil }
            let frac = fractionBox.withLock { $0 }
            return (200, makeQuotaResponseJSON(pctFraction: frac, resetTime: "2026-12-01T19:00:00Z"))
        }

        let clock = OSAllocatedUnfairLock(initialState: now)
        let client = makeClient(daemonDir: dir, clock: clock, livePids: [201])
        let initial = await client.fetchQuotaSummary()
        XCTAssertEqual(initial.first?.remainingPct, 44.5)
        let rev1 = await client.cachedQuotaSnapshotWithRevision().revision

        fractionBox.withLock { $0 = 1.0 }
        clock.withLock { $0 = now.addingTimeInterval(2) }
        let cached = await client.fetchQuotaSummary()
        XCTAssertEqual(cached.first?.remainingPct, 44.5)

        let forced = await client.fetchQuotaSummary(forceRefresh: true)
        let rev2 = await client.cachedQuotaSnapshotWithRevision().revision
        XCTAssertEqual(forced.first?.remainingPct, 100.0)
        XCTAssertGreaterThan(rev2, rev1)
    }

    func testExpiredResetTimeShortensCacheTTLTo3Seconds() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agypulse-ttl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Date(timeIntervalSince1970: 1_796_100_000)
        let pastISO = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(-30))
        let futureISO = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(3600))
        try writeDaemonJSON(dir: dir, pid: 301, port: 63001, token: "tok", mtime: now)

        let resetBox = OSAllocatedUnfairLock(initialState: pastISO)
        MockRefreshURLProtocol.setHandler { req in
            guard req.url?.port == 63001 else { return nil }
            let path = req.url?.path ?? ""
            if path.hasSuffix("GetUserStatus") {
                return (200, Data(#"{"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[]}}}"#.utf8))
            }
            let iso = resetBox.withLock { $0 }
            return (200, makeQuotaResponseJSON(pctFraction: 0.80, resetTime: iso))
        }

        let clock = OSAllocatedUnfairLock(initialState: now)
        let client = makeClient(daemonDir: dir, clock: clock, livePids: [301])

        // 1. 缓存中的 resetTime 已过期（pastISO <= now）时，仅 4 秒即视为过期（3s 短冷却）
        _ = await client.fetchQuotaSummary()
        clock.withLock { $0 = now.addingTimeInterval(4) }
        let stalePast = await client.isQuotaCacheStale()
        XCTAssertTrue(stalePast)

        // 2. 重置为未来周期（futureISO > now）后，恢复为 15s TTL（4 秒内不失效）
        resetBox.withLock { $0 = futureISO }
        _ = await client.fetchQuotaSummary(forceRefresh: true)
        clock.withLock { $0 = now.addingTimeInterval(8) }
        let staleFuture = await client.isQuotaCacheStale()
        XCTAssertFalse(staleFuture)
    }

    func testReconcileExpired5hBucketWithUserStatusPreservesOtherGroups() async throws {
        let now = Date(timeIntervalSince1970: 1_796_100_000)
        let pastISO = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(-60))
        let newISO = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(18_000))
        let otherFutureISO = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(7200))

        let staleSummary = [
            QuotaBucket(id: "gemini-5h", group: "Gemini Models", window: "5h", remainingPct: 44.5, resetTime: pastISO),
            QuotaBucket(id: "gemini-weekly", group: "Gemini Models", window: "weekly", remainingPct: 60.0, resetTime: otherFutureISO),
            QuotaBucket(id: "3p-5h", group: "Claude and GPT models", window: "5h", remainingPct: 88.0, resetTime: otherFutureISO),
        ]
        let item1 = #"{"label":"Gemini Test Pro (High)","quotaInfo":{"remainingFraction":1.0,"resetTime":"\#(newISO)"}}"#
        let item2 = #"{"label":"Claude Test Sonnet","quotaInfo":{"remainingFraction":0.75,"resetTime":"\#(newISO)"}}"#
        let userStatusString = #"{"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[\#(item1),\#(item2)]}}}"#
        let userStatusJSON = Data(userStatusString.utf8)

        let reconciled = LanguageServerQuotaClient.reconcileExpiredQuotasWithUserStatus(
            summaryBuckets: staleSummary,
            userStatusJSON: userStatusJSON,
            now: now
        )
        XCTAssertEqual(reconciled[0].remainingPct, 100.0)
        XCTAssertEqual(reconciled[0].resetTime, newISO)
        XCTAssertEqual(reconciled[1], staleSummary[1])
        XCTAssertEqual(reconciled[2], staleSummary[2])
    }

    func testTelemetryServiceForceRefreshQuotaWithin15sTTL() async throws {
        let rootDir = FileManager.default.temporaryDirectory.appendingPathComponent("agypulse-svc-\(UUID().uuidString)")
        let daemonDir = rootDir.appendingPathComponent("daemon")
        try FileManager.default.createDirectory(at: daemonDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let now = Date(timeIntervalSince1970: 1_796_100_000)
        try writeDaemonJSON(dir: daemonDir, pid: 401, port: 64001, token: "tok", mtime: now)
        let fractionBox = OSAllocatedUnfairLock(initialState: 0.445)
        MockRefreshURLProtocol.setHandler { req in
            guard req.url?.port == 64001 else { return nil }
            if req.url?.path.hasSuffix("GetUserStatus") == true {
                return (200, Data(#"{"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[]}}}"#.utf8))
            }
            let frac = fractionBox.withLock { $0 }
            return (200, makeQuotaResponseJSON(pctFraction: frac, resetTime: "2026-12-01T19:00:00Z"))
        }

        let clock = OSAllocatedUnfairLock(initialState: now)
        let client = makeClient(daemonDir: daemonDir, clock: clock, livePids: [401])
        let service = TelemetryService(antigravityDir: rootDir, quotaClient: client, nowProvider: { clock.withLock { $0 } })

        let first = await service.fetchSnapshot(waitForRemoteQuota: true)
        XCTAssertEqual(first.quotas.first?.remainingPct, 44.5)

        fractionBox.withLock { $0 = 1.0 }
        clock.withLock { $0 = now.addingTimeInterval(2) }
        let refreshed = await service.fetchSnapshot(forceRefreshQuota: true)
        XCTAssertEqual(refreshed.quotas.first?.remainingPct, 100.0)
    }
}
