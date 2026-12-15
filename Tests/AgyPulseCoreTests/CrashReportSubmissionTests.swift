import AgyPulseCore
import Foundation
import XCTest

private final class CapturedCrashRequests: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []

    func append(_ request: URLRequest) {
        lock.withLock {
            requests.append(request)
        }
    }

    var snapshot: [URLRequest] {
        lock.withLock { requests }
    }
}

/// 崩溃摘要 PostHog 匿名上报门禁、频控去重、失败重试与 GitHub Issue 构造单测
final class CrashReportSubmissionTests: XCTestCase {
    private let validHost = "https://analytics.example.com"
    private let validApiKey = "demo-project-key-for-unit-tests"

    private func makeReleaseConfig(
        isDebugBuild: Bool = false,
        isUserEnabled: Bool = true
    ) -> InstallAnalyticsConfiguration {
        InstallAnalyticsConfiguration(
            host: validHost,
            apiKey: validApiKey,
            isDebugBuild: isDebugBuild,
            isUserEnabled: isUserEnabled,
            isPreviewProcess: false
        )
    }

    private func makeRuntime() -> InstallAnalyticsRuntimeContext {
        InstallAnalyticsRuntimeContext(
            appVersion: "1.0.1",
            build: "25",
            arch: "arm64",
            osMajor: "26",
            locale: "zh-Hans"
        )
    }

    private func makeIsolatedDefaults() throws -> (UserDefaults, String) {
        let suiteName = "com.hangox.AgyPulse.tests.crash.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        return (defaults, suiteName)
    }

    private func makeSummaries(count: Int) throws -> [SanitizedCrashSummary] {
        try (1 ... count).map { idx in
            let data = try IPSCrashFixtureBuilder.makeSampleIPSData(incidentId: "INC-\(idx)")
            return try XCTUnwrap(IPSReportParser.parse(data: data, fileName: "AgyPulse-\(idx).ips"))
        }
    }

    func testSubmissionMutesOnDebugOptOutAndRetriesHTTPFailures() async throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let analyticsStore = InstallAnalyticsStore(userDefaults: defaults)
        let crashStore = CrashReportStore(userDefaults: defaults)
        let runtime = makeRuntime()
        let summaries = try makeSummaries(count: 2)
        let blockedCapture = CapturedCrashRequests()

        for blockedConfig in [
            makeReleaseConfig(isDebugBuild: true, isUserEnabled: true),
            makeReleaseConfig(isDebugBuild: false, isUserEnabled: false),
        ] {
            let delivered = await CrashReportSubmissionPolicy.submitPendingReports(
                summaries: summaries,
                configuration: blockedConfig,
                analyticsStore: analyticsStore,
                crashStore: crashStore,
                runtime: runtime
            ) { req in
                blockedCapture.append(req)
                return HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
            }
            XCTAssertTrue(delivered.isEmpty)
        }
        XCTAssertEqual(blockedCapture.snapshot.count, 0)

        let failDelivered = await CrashReportSubmissionPolicy.submitPendingReports(
            summaries: [summaries[0]],
            configuration: makeReleaseConfig(),
            analyticsStore: analyticsStore,
            crashStore: crashStore,
            runtime: runtime
        ) { req in
            HTTPURLResponse(url: req.url!, statusCode: 500, httpVersion: nil, headerFields: nil)
        }
        XCTAssertTrue(failDelivered.isEmpty)
        XCTAssertFalse(crashStore.hasReported(incidentId: "INC-1"))
    }

    func testSubmissionCapsAtThreeDeduplicatesAndEnforcesNilIP() async throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let analyticsStore = InstallAnalyticsStore(userDefaults: defaults)
        let crashStore = CrashReportStore(userDefaults: defaults)
        let runtime = makeRuntime()
        let summaries = try makeSummaries(count: 4)

        let firstCapture = CapturedCrashRequests()
        let firstBatch = await CrashReportSubmissionPolicy.submitPendingReports(
            summaries: summaries,
            configuration: makeReleaseConfig(),
            analyticsStore: analyticsStore,
            crashStore: crashStore,
            runtime: runtime
        ) { req in
            firstCapture.append(req)
            return HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
        }
        XCTAssertEqual(firstBatch, ["INC-1", "INC-2", "INC-3"])
        XCTAssertEqual(firstCapture.snapshot.count, 3)

        let body = try XCTUnwrap(firstCapture.snapshot.first?.httpBody)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["event"] as? String, "app_crashed")
        let props = try XCTUnwrap(json["properties"] as? [String: Any])
        XCTAssertTrue(props["$ip"] is NSNull)
        XCTAssertEqual(props["incident_id"] as? String, "INC-1")
        XCTAssertEqual(props["exception_type"] as? String, "EXC_BREAKPOINT")
        XCTAssertEqual(props["exception_signal"] as? String, "SIGTRAP")

        let secondCapture = CapturedCrashRequests()
        let secondBatch = await CrashReportSubmissionPolicy.submitPendingReports(
            summaries: summaries,
            configuration: makeReleaseConfig(),
            analyticsStore: analyticsStore,
            crashStore: crashStore,
            runtime: runtime
        ) { req in
            secondCapture.append(req)
            return HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
        }
        XCTAssertEqual(secondBatch, ["INC-4"])
        XCTAssertEqual(secondCapture.snapshot.count, 1)
    }

    func testCrashDiagnosticReportBuilderBuildsValidGitHubIssueURL() throws {
        let data = try IPSCrashFixtureBuilder.makeSampleIPSData()
        let summary = try XCTUnwrap(
            IPSReportParser.parse(data: data, fileName: "AgyPulse-2026-12-13-015839.ips")
        )
        let artifacts = CrashDiagnosticReportBuilder.build(summary: summary, userNote: "拖拽窗口后闪退")
        let components = try XCTUnwrap(URLComponents(url: artifacts.githubIssueURL, resolvingAgainstBaseURL: false))
        let queryMap = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        )

        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "github.com")
        XCTAssertEqual(queryMap["labels"], "bug,crash")
        XCTAssertTrue(queryMap["title"]?.contains("[Crash]") == true)
        XCTAssertTrue(queryMap["body"]?.contains(summary.fingerprint) == true)
        XCTAssertTrue(artifacts.suggestedFileName.hasSuffix("\(summary.fingerprint).json"))
    }
}
