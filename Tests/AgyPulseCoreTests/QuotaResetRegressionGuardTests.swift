import Foundation
import os
import XCTest
@testable import AgyPulseCore

private final class GuardNoopRunner: CommandRunning {
    func run(executablePath: String, arguments: [String]) throws -> String { "" }
}

/// 隔离的防回退守卫测试 URLProtocol
private class MockGuardURLProtocol: URLProtocol {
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

private func makePairQuotaJSON(
    frac5h: Double,
    reset5h: String,
    fracWeekly: Double,
    resetWeekly: String
) -> Data {
    let b5h = #"{"bucketId":"gemini-5h","window":"5h","remainingFraction":\#(frac5h),"resetTime":"\#(reset5h)"}"#
    let bWk = #"{"bucketId":"gemini-weekly","window":"weekly","remainingFraction":\#(fracWeekly),"resetTime":"\#(resetWeekly)"}"#
    let json = #"{"response":{"groups":[{"displayName":"Gemini Models","buckets":[\#(b5h),\#(bWk)]}]}}"#
    return Data(json.utf8)
}

private func makeUserStatusJSON(email: String, geminiFrac: Double, geminiReset: String) -> Data {
    let model = #"{"label":"Gemini Test Pro (High)","quotaInfo":{"remainingFraction":\#(geminiFrac),"resetTime":"\#(geminiReset)"}}"#
    let json = #"{"userStatus":{"email":"\#(email)","cascadeModelConfigData":{"clientModelConfigs":[\#(model)]}}}"#
    return Data(json.utf8)
}

/// 配额重置周期单调防回退守卫、真实切号与端点切换单测
final class QuotaResetRegressionGuardTests: XCTestCase {
    private func makeClient(
        daemonDir: URL,
        clock: OSAllocatedUnfairLock<Date>,
        livePids: Set<Int>
    ) -> LanguageServerQuotaClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockGuardURLProtocol.self]
        return LanguageServerQuotaClient(
            commandRunner: GuardNoopRunner(),
            urlSession: URLSession(configuration: config),
            modelCatalog: ModelCatalog(),
            daemonDirectory: daemonDir,
            isProcessAlive: { livePids.contains($0) },
            environmentProvider: { [:] },
            nowProvider: { clock.withLock { $0 } }
        )
    }

    private func writeHub(dir: URL, pid: Int, port: Int, token: String, mtime: Date) throws {
        let json = #"{"pid":\#(pid),"httpsPort":\#(port - 1),"httpPort":\#(port),"lsVersion":"2.36.0","csrfToken":"\#(token)"}"#
        let url = dir.appendingPathComponent("hub_\(port).json")
        try Data(json.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
    }

    func testUpstreamRegressionBounceIsBlockedAndPatchedByUserStatusUntilRecovered() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agypulse-guard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let t0 = Date(timeIntervalSince1970: 1_796_100_000)
        try writeHub(dir: dir, pid: 501, port: 65001, token: "tok", mtime: t0)

        let new5h = TelemetryCopyFormatter.formatISO8601String(t0.addingTimeInterval(17_760))
        let newWk = TelemetryCopyFormatter.formatISO8601String(t0.addingTimeInterval(601_200))
        let old5h = TelemetryCopyFormatter.formatISO8601String(t0.addingTimeInterval(10_920))
        let oldWk = TelemetryCopyFormatter.formatISO8601String(t0.addingTimeInterval(172_800))

        let phaseBox = OSAllocatedUnfairLock(initialState: 0)
        MockGuardURLProtocol.setHandler { req in
            guard req.url?.port == 65001 else { return nil }
            let phase = phaseBox.withLock { $0 }
            if req.url?.path.hasSuffix("GetUserStatus") == true {
                let frac = phase >= 1 ? 0.970 : 1.0
                return (200, makeUserStatusJSON(email: "user-a@example.com", geminiFrac: frac, geminiReset: new5h))
            }
            switch phase {
            case 0:
                return (200, makePairQuotaJSON(frac5h: 1.0, reset5h: new5h, fracWeekly: 1.0, resetWeekly: newWk))
            case 1:
                return (200, makePairQuotaJSON(frac5h: 0.978, reset5h: old5h, fracWeekly: 0.445, resetWeekly: oldWk))
            default:
                return (200, makePairQuotaJSON(frac5h: 0.965, reset5h: new5h, fracWeekly: 0.991, resetWeekly: newWk))
            }
        }

        let clock = OSAllocatedUnfairLock(initialState: t0)
        let client = makeClient(daemonDir: dir, clock: clock, livePids: [501])
        _ = await client.syncModelCatalog()
        let first = await client.fetchQuotaSummary()
        XCTAssertEqual(first.map(\.remainingPct), [100.0, 100.0])

        // 2 分钟后上游抖动吐回旧周期：周额度必须保持 100%，5h 由 GetUserStatus 修补为 97.0%
        phaseBox.withLock { $0 = 1 }
        clock.withLock { $0 = t0.addingTimeInterval(120) }
        let bounced = await client.fetchQuotaSummary(forceRefresh: true)
        XCTAssertEqual(bounced[0].remainingPct, 97.0)
        XCTAssertEqual(bounced[0].resetTime, new5h)
        XCTAssertEqual(bounced[1].remainingPct, 100.0)
        XCTAssertEqual(bounced[1].resetTime, newWk)

        // 再过 2 分钟恢复新周期：正常更新为 96.5% / 99.1%
        phaseBox.withLock { $0 = 2 }
        clock.withLock { $0 = t0.addingTimeInterval(240) }
        let recovered = await client.fetchQuotaSummary(forceRefresh: true)
        XCTAssertEqual(recovered.map(\.remainingPct), [96.5, 99.1])
    }

    func testSameCycleNormalConsumptionAndSmallClockJitterAreAllowed() {
        let now = Date(timeIntervalSince1970: 1_796_100_000)
        let reset0 = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(18_000))
        let resetJitter = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(18_000 - 30))

        var guardState = QuotaResetRegressionGuard()
        let prev = [QuotaBucket(id: "gemini-5h", group: "Gemini Models", window: "5h", remainingPct: 100.0, resetTime: reset0)]
        let next = [QuotaBucket(id: "gemini-5h", group: "Gemini Models", window: "5h", remainingPct: 97.5, resetTime: resetJitter)]

        XCTAssertFalse(QuotaResetRegressionGuard.hasResetTimeRegression(previous: prev, incoming: next, now: now))
        let out = guardState.reconcile(previous: prev, incoming: next, now: now)
        XCTAssertEqual(out.first?.remainingPct, 97.5)
        XCTAssertEqual(out.first?.resetTime, resetJitter)
    }

    func testAccountSwitchImmediatelyAcceptsEarlierResetCycle() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agypulse-acct-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let t0 = Date(timeIntervalSince1970: 1_796_100_000)
        try writeHub(dir: dir, pid: 601, port: 65011, token: "tok", mtime: t0)
        let newReset = TelemetryCopyFormatter.formatISO8601String(t0.addingTimeInterval(600_000))
        let earlierReset = TelemetryCopyFormatter.formatISO8601String(t0.addingTimeInterval(172_800))

        let switchedBox = OSAllocatedUnfairLock(initialState: false)
        MockGuardURLProtocol.setHandler { req in
            guard req.url?.port == 65011 else { return nil }
            let switched = switchedBox.withLock { $0 }
            if req.url?.path.hasSuffix("GetUserStatus") == true {
                let email = switched ? "user-b@example.com" : "user-a@example.com"
                return (200, makeUserStatusJSON(email: email, geminiFrac: switched ? 0.445 : 1.0, geminiReset: earlierReset))
            }
            let frac = switched ? 0.445 : 1.0
            let reset = switched ? earlierReset : newReset
            return (200, makePairQuotaJSON(frac5h: frac, reset5h: reset, fracWeekly: frac, resetWeekly: reset))
        }

        let clock = OSAllocatedUnfairLock(initialState: t0)
        let client = makeClient(daemonDir: dir, clock: clock, livePids: [601])
        _ = await client.syncModelCatalog()
        let first = await client.fetchQuotaSummary()
        XCTAssertEqual(first.first?.remainingPct, 100.0)

        switchedBox.withLock { $0 = true }
        clock.withLock { $0 = t0.addingTimeInterval(30) }
        let afterSwitch = await client.fetchQuotaSummary(forceRefresh: true)
        XCTAssertEqual(afterSwitch.first?.remainingPct, 44.5)
        XCTAssertEqual(afterSwitch.first?.resetTime, earlierReset)
    }

    func testSustainedEarlierCycleUnlocksAfterSixMinuteHoldTimeout() {
        let t0 = Date(timeIntervalSince1970: 1_796_100_000)
        let newReset = TelemetryCopyFormatter.formatISO8601String(t0.addingTimeInterval(600_000))
        let earlierReset = TelemetryCopyFormatter.formatISO8601String(t0.addingTimeInterval(172_800))

        var guardState = QuotaResetRegressionGuard()
        let prev = [
            QuotaBucket(id: "gemini-weekly", group: "Gemini Models", window: "weekly", remainingPct: 100.0, resetTime: newReset),
        ]
        let earlier = [
            QuotaBucket(id: "gemini-weekly", group: "Gemini Models", window: "weekly", remainingPct: 44.5, resetTime: earlierReset),
        ]

        let heldAt0 = guardState.reconcile(previous: prev, incoming: earlier, now: t0)
        XCTAssertEqual(heldAt0.first?.remainingPct, 100.0)

        let heldAt300 = guardState.reconcile(previous: prev, incoming: earlier, now: t0.addingTimeInterval(300))
        XCTAssertEqual(heldAt300.first?.remainingPct, 100.0)

        let releasedAt365 = guardState.reconcile(
            previous: prev,
            incoming: earlier,
            now: t0.addingTimeInterval(365)
        )
        XCTAssertEqual(releasedAt365.first?.remainingPct, 44.5)
    }

    func testDaemonEndpointSwitchResetsRegressionGuard() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agypulse-hub-reset-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let t0 = Date(timeIntervalSince1970: 1_796_100_000)
        try writeHub(dir: dir, pid: 701, port: 65101, token: "tok-1", mtime: t0)
        let newReset = TelemetryCopyFormatter.formatISO8601String(t0.addingTimeInterval(600_000))
        let earlierReset = TelemetryCopyFormatter.formatISO8601String(t0.addingTimeInterval(172_800))

        MockGuardURLProtocol.setHandler { req in
            guard let port = req.url?.port else { return nil }
            if req.url?.path.hasSuffix("GetUserStatus") == true {
                return (200, makeUserStatusJSON(email: "user@example.com", geminiFrac: 0.445, geminiReset: earlierReset))
            }
            if port == 65101 {
                return (200, makePairQuotaJSON(frac5h: 1.0, reset5h: newReset, fracWeekly: 1.0, resetWeekly: newReset))
            }
            if port == 65102 {
                return (200, makePairQuotaJSON(frac5h: 0.445, reset5h: earlierReset, fracWeekly: 0.445, resetWeekly: earlierReset))
            }
            return (401, Data())
        }

        let clock = OSAllocatedUnfairLock(initialState: t0)
        let client = makeClient(daemonDir: dir, clock: clock, livePids: [701, 702])
        let first = await client.fetchQuotaSummary()
        XCTAssertEqual(first.first?.remainingPct, 100.0)

        try writeHub(dir: dir, pid: 702, port: 65102, token: "tok-2", mtime: t0.addingTimeInterval(5))
        let switched = await client.fetchQuotaSummary(forceRefresh: true)
        XCTAssertEqual(switched.first?.remainingPct, 44.5)
    }
}
