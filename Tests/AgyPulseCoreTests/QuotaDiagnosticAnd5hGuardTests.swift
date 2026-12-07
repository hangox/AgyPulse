import Foundation
import os
import XCTest
@testable import AgyPulseCore

private final class DiagNoopRunner: CommandRunning {
    func run(executablePath: String, arguments: [String]) throws -> String { "" }
}

private class MockDiagURLProtocol: URLProtocol {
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

final class QuotaDiagnosticAnd5hGuardTests: XCTestCase {
    private func makeClient(
        daemonDir: URL,
        clock: OSAllocatedUnfairLock<Date>,
        livePids: Set<Int>
    ) -> LanguageServerQuotaClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockDiagURLProtocol.self]
        return LanguageServerQuotaClient(
            commandRunner: DiagNoopRunner(),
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

    func testReconcileExpired5hIgnoresLongHorizonModelCandidates() {
        let now = Date(timeIntervalSince1970: 1_796_200_000)
        let pastISO = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(-60))
        let valid5hISO = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(4.5 * 3600))
        let long18hISO = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(18.65 * 3600))

        let summary = [
            QuotaBucket(id: "gemini-5h", group: "Gemini Models", window: "5h", remainingPct: 40.0, resetTime: pastISO),
        ]
        let validItem = #"{"label":"Gemini Pro (Medium)","quotaInfo":{"remainingFraction":0.92,"resetTime":"\#(valid5hISO)"}}"#
        let longItem = #"{"label":"Gemini Long Cooldown","quotaInfo":{"remainingFraction":0.063,"resetTime":"\#(long18hISO)"}}"#
        let bothJSON = Data(#"{"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[\#(validItem),\#(longItem)]}}}"#.utf8)

        let reconciled = LanguageServerQuotaClient.reconcileExpiredQuotasWithUserStatus(
            summaryBuckets: summary,
            userStatusJSON: bothJSON,
            now: now
        )
        XCTAssertEqual(reconciled[0].remainingPct, 92.0)
        XCTAssertEqual(reconciled[0].resetTime, valid5hISO)

        // 若仅存在 18h+ 超窗模型，严禁污染 gemini-5h
        let onlyLongJSON = Data(#"{"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[\#(longItem)]}}}"#.utf8)
        let untouched = LanguageServerQuotaClient.reconcileExpiredQuotasWithUserStatus(
            summaryBuckets: summary,
            userStatusJSON: onlyLongJSON,
            now: now
        )
        XCTAssertEqual(untouched[0], summary[0])
    }

    func testCorruptedLongHorizon5hCacheImmediatelyHealsWhenNormal5hArrives() {
        let now = Date(timeIntervalSince1970: 1_796_200_000)
        let corrupted18h = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(18.65 * 3600))
        let valid5h = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(4.9 * 3600))

        var guardState = QuotaResetRegressionGuard()
        let corruptedPrev = [
            QuotaBucket(id: "gemini-5h", group: "Gemini Models", window: "5h", remainingPct: 6.3, resetTime: corrupted18h),
        ]
        let incomingValid = [
            QuotaBucket(id: "gemini-5h", group: "Gemini Models", window: "5h", remainingPct: 88.0, resetTime: valid5h),
        ]

        XCTAssertFalse(
            QuotaResetRegressionGuard.hasResetTimeRegression(previous: corruptedPrev, incoming: incomingValid, now: now)
        )
        let healed = guardState.reconcile(previous: corruptedPrev, incoming: incomingValid, now: now)
        XCTAssertEqual(healed.first?.remainingPct, 88.0)
        XCTAssertEqual(healed.first?.resetTime, valid5h)
    }

    func testPatched5hBounceStillUnlocksAfterSixMinuteTimeout() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agypulse-5h-unlock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let t0 = Date(timeIntervalSince1970: 1_796_200_000)
        try writeHub(dir: dir, pid: 801, port: 65201, token: "tok-unlock", mtime: t0)
        let new5h = TelemetryCopyFormatter.formatISO8601String(t0.addingTimeInterval(17_800))
        let earlier5h = TelemetryCopyFormatter.formatISO8601String(t0.addingTimeInterval(12_000))

        let phaseBox = OSAllocatedUnfairLock(initialState: 0)
        MockDiagURLProtocol.setHandler { req in
            guard req.url?.port == 65201 else { return nil }
            if req.url?.path.hasSuffix("GetUserStatus") == true {
                let item = #"{"label":"Gemini Pro","quotaInfo":{"remainingFraction":0.95,"resetTime":"\#(new5h)"}}"#
                let payload = #"{"userStatus":{"email":"acct@example.com","cascadeModelConfigData":{"clientModelConfigs":[\#(item)]}}}"#
                return (200, Data(payload.utf8))
            }
            let phase = phaseBox.withLock { $0 }
            let frac = phase == 0 ? 1.0 : 0.62
            let reset = phase == 0 ? new5h : earlier5h
            let b = #"{"bucketId":"gemini-5h","window":"5h","remainingFraction":\#(frac),"resetTime":"\#(reset)"}"#
            return (200, Data(#"{"response":{"groups":[{"displayName":"Gemini Models","buckets":[\#(b)]}]}}"#.utf8))
        }

        let clock = OSAllocatedUnfairLock(initialState: t0)
        let client = makeClient(daemonDir: dir, clock: clock, livePids: [801])
        let initial = await client.fetchQuotaSummary()
        XCTAssertEqual(initial.first?.remainingPct, 100.0)

        // 120s 时持续被拦截但仍使用合法 GetUserStatus 修补实时余量（95%）
        phaseBox.withLock { $0 = 1 }
        clock.withLock { $0 = t0.addingTimeInterval(120) }
        let at120 = await client.fetchQuotaSummary(forceRefresh: true)
        XCTAssertEqual(at120.first?.remainingPct, 95.0)
        XCTAssertEqual(at120.first?.resetTime, new5h)

        // 370s 后继续返回 earlier5h：GetUserStatus 不再清零计时器，必须超时解锁采纳 62%
        clock.withLock { $0 = t0.addingTimeInterval(500) }
        let afterTimeout = await client.fetchQuotaSummary(forceRefresh: true)
        XCTAssertEqual(afterTimeout.first?.remainingPct, 62.0)
        XCTAssertEqual(afterTimeout.first?.resetTime, earlier5h)
    }

    func testCaptureSanitizedDiagnosticsStripsCsrfTokensAndPersonalIdentity() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agypulse-diag-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Date(timeIntervalSince1970: 1_796_200_000)
        let secretToken = "super-secret-csrf-token-9988"
        try writeHub(dir: dir, pid: 901, port: 65301, token: secretToken, mtime: now)
        let reset5h = TelemetryCopyFormatter.formatISO8601String(now.addingTimeInterval(3600))

        MockDiagURLProtocol.setHandler { req in
            guard req.url?.port == 65301 else { return nil }
            if req.url?.path.hasSuffix("GetUserStatus") == true {
                let model = #"{"label":"Gemini Pro","modelOrAlias":{"model":"MODEL_G"},"#
                    + #""quotaInfo":{"remainingFraction":0.85,"resetTime":"\#(reset5h)"}}"#
                let body = #"{"userStatus":{"email":"private-user@example.com","#
                    + #""name":"Secret Person","cascadeModelConfigData":{"clientModelConfigs":[\#(model)]}}}"#
                return (200, Data(body.utf8))
            }
            let b = #"{"bucketId":"gemini-5h","window":"5h","remainingFraction":0.85,"resetTime":"\#(reset5h)"}"#
            return (200, Data(#"{"response":{"groups":[{"displayName":"Gemini Models","buckets":[\#(b)]}]}}"#.utf8))
        }

        let clock = OSAllocatedUnfairLock(initialState: now)
        let client = makeClient(daemonDir: dir, clock: clock, livePids: [901])
        _ = await client.fetchQuotaSummary()
        let raw = await client.captureSanitizedDiagnostics()

        XCTAssertEqual(raw.activeEndpointPort, 65301)
        XCTAssertEqual(raw.daemonEntries.count, 1)
        XCTAssertEqual(raw.summaryBuckets.first?.bucketId, "gemini-5h")
        XCTAssertEqual(raw.userStatusModelQuotas.first?.modelId, "MODEL_G")

        let ctx = QuotaDiagnosticContext(
            appVersion: "v0.9.2 (Build 17)",
            macOSVersion: "Version 26.2",
            activeModel: "Gemini Pro",
            showQuotaDecimals: true,
            statusBarRenderedText: "Gemini 5h 剩85.0%",
            userObservation: "路径 /Users/testperson/workspace 与邮箱 test@example.com 官方显示不同",
            rawPayload: raw
        )
        let artifacts = QuotaDiagnosticReportBuilder.build(context: ctx)

        for output in [artifacts.sanitizedJSON, artifacts.aiPRPromptMarkdown, artifacts.githubPRBodyMarkdown] {
            XCTAssertFalse(output.contains(secretToken))
            XCTAssertFalse(output.contains("private-user@example.com"))
            XCTAssertFalse(output.contains("Secret Person"))
            XCTAssertFalse(output.contains("/Users/testperson"))
            XCTAssertFalse(output.contains("test@example.com"))
            XCTAssertTrue(output.contains("gemini-5h"))
        }
        XCTAssertTrue(artifacts.aiPRPromptMarkdown.contains("https://github.com/hangox/AgyPulse"))
        XCTAssertEqual(artifacts.githubComparePRURL.absoluteString, "https://github.com/hangox/AgyPulse/compare")
    }

    func testGitHubIssueURLHandlesLongPayloadGracefully() {
        let now = Date(timeIntervalSince1970: 1_796_200_000)
        let manyModels = (0..<120).map { idx in
            RawUserStatusModelQuotaDiagnostic(
                label: "Model Variant \(idx) With Extra Descriptive Label",
                modelId: "MODEL_\(idx)",
                remainingFraction: 0.5,
                resetTime: "2026-12-07T15:00:00Z"
            )
        }
        let raw = QuotaRawDiagnosticPayload(
            capturedAtISO: TelemetryCopyFormatter.formatISO8601String(now),
            activeEndpointPort: 65401,
            daemonEntries: [],
            summaryBuckets: [],
            userStatusModelQuotas: manyModels,
            cachedQuotas: [],
            heldRegressionBucketIDs: [],
            quotaRevision: 3
        )
        let artifacts = QuotaDiagnosticReportBuilder.build(
            context: QuotaDiagnosticContext(
                appVersion: "v0.9.2",
                macOSVersion: "macOS 26.2",
                activeModel: "Gemini Pro",
                showQuotaDecimals: true,
                statusBarRenderedText: "Gemini 5h 剩50.0%",
                userObservation: "超长诊断负载 URL 截断测试",
                rawPayload: raw
            )
        )
        XCTAssertEqual(artifacts.githubIssueURL.host, "github.com")
        XCTAssertLessThanOrEqual(artifacts.githubIssueURL.absoluteString.count, 6000)
    }
}
