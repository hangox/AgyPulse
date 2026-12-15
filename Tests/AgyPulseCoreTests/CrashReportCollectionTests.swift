import AgyPulseCore
import Foundation
import XCTest

/// 构造脱敏 `.ips` 样本数据的测试夹具辅助函数
enum IPSCrashFixtureBuilder {
    static func makeSampleIPSData(
        incidentId: String = "11111111-2222-4333-8444-555555555555",
        timestamp: String = "2026-12-13 01:58:39.00 +0800",
        appName: String = "AgyPulse",
        bugType: String = "309",
        appVersion: String = "0.9.4",
        buildVersion: String = "19",
        topSymbol: String = "WindowGeometryProbe.collectOrderedHostEntries(from:onScreenWindows:pid:)"
    ) throws -> Data {
        let header: [String: Any] = [
            "app_name": appName,
            "name": appName,
            "timestamp": timestamp,
            "app_version": appVersion,
            "build_version": buildVersion,
            "bug_type": bugType,
            "os_version": "macOS 26.3 (25D125)",
            "incident_id": incidentId,
        ]
        let body = makeSampleBody(
            incidentId: incidentId,
            timestamp: timestamp,
            appName: appName,
            bugType: bugType,
            topSymbol: topSymbol
        )
        let headerData = try JSONSerialization.data(withJSONObject: header)
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        let headerString = try XCTUnwrap(String(data: headerData, encoding: .utf8))
        let bodyString = try XCTUnwrap(String(data: bodyData, encoding: .utf8))
        return Data((headerString + "\n" + bodyString).utf8)
    }

    private static func makeSampleBody(
        incidentId: String,
        timestamp: String,
        appName: String,
        bugType: String,
        topSymbol: String
    ) -> [String: Any] {
        [
            "bug_type": bugType,
            "captureTime": timestamp,
            "procName": appName,
            "procPath": "/Users/alice/Applications/AgyPulse.app/Contents/MacOS/AgyPulse",
            "cpuType": "ARM-64",
            "incident": incidentId,
            "exception": [
                "type": "EXC_BREAKPOINT",
                "signal": "SIGTRAP",
                "codes": "0x0000000000000001, 0x0000000102ea3618",
            ],
            "termination": [
                "code": 5,
                "namespace": "SIGNAL",
                "indicator": "Trace/BPT trap: 5 for alice@example.com",
            ],
            "asi": ["libsystem_c.dylib": ["secret token leak /Users/alice/private"]],
            "faultingThread": 0,
            "usedImages": makeSampleImages(),
            "threads": makeSampleThreads(topSymbol: topSymbol),
        ]
    }

    private static func makeSampleImages() -> [[String: Any]] {
        [
            [
                "name": "AgyPulse",
                "base": 4_340_383_744,
                "path": "/Users/alice/Applications/AgyPulse.app/Contents/MacOS/AgyPulse",
            ],
            [
                "name": "libswift_Concurrency.dylib",
                "base": 6_880_000_000,
                "path": "/usr/lib/swift/libswift_Concurrency.dylib",
            ],
        ]
    }

    private static func makeSampleThreads(topSymbol: String) -> [[String: Any]] {
        [
            [
                "queue": "com.apple.main-thread",
                "frames": [
                    [
                        "imageIndex": 0,
                        "imageOffset": 3_520_024,
                        "symbol": "\(topSymbol) (/Users/alice/Code/Window.swift:75)",
                        "symbolLocation": 2476,
                    ],
                    [
                        "imageIndex": 1,
                        "imageOffset": 447_261,
                        "symbol": "completeTaskWithClosure(swift::AsyncContext*, swift::SwiftError*)",
                        "symbolLocation": 1,
                    ],
                ],
            ],
        ]
    }
}

/// 原生 `.ips` 崩溃解析、白名单脱敏与目录扫描去重单测
final class CrashReportCollectionTests: XCTestCase {
    func testParseExtractsSanitizedSummaryStripsPIIAndKeepsStableFingerprint() throws {
        let dataA = try IPSCrashFixtureBuilder.makeSampleIPSData(
            incidentId: "AAAA1111-2222-4333-8444-555555555555",
            timestamp: "2026-12-13 01:58:39.00 +0800"
        )
        let dataB = try IPSCrashFixtureBuilder.makeSampleIPSData(
            incidentId: "BBBB1111-2222-4333-8444-555555555555",
            timestamp: "2026-12-13 02:10:00.00 +0800"
        )

        let summaryA = try XCTUnwrap(
            IPSReportParser.parse(data: dataA, fileName: "AgyPulse-2026-12-13-015839.ips")
        )
        let summaryB = try XCTUnwrap(
            IPSReportParser.parse(data: dataB, fileName: "AgyPulse-2026-12-13-021000.ips")
        )

        XCTAssertEqual(summaryA.appVersion, "0.9.4")
        XCTAssertEqual(summaryA.build, "19")
        XCTAssertEqual(summaryA.arch, "arm64")
        XCTAssertEqual(summaryA.osVersion, "macOS 26.3 (25D125)")
        XCTAssertEqual(summaryA.exceptionType, "EXC_BREAKPOINT")
        XCTAssertEqual(summaryA.exceptionSignal, "SIGTRAP")
        XCTAssertEqual(summaryA.faultingThreadIndex, 0)
        XCTAssertEqual(summaryA.faultingThreadQueue, "com.apple.main-thread")
        XCTAssertEqual(summaryA.frames.count, 2)
        XCTAssertEqual(summaryA.frames[0].image, "AgyPulse")
        XCTAssertTrue(summaryA.topAppFrame?.contains("collectOrderedHostEntries") == true)

        XCTAssertEqual(summaryA.fingerprint.count, 16)
        XCTAssertEqual(summaryA.fingerprint, summaryB.fingerprint)

        let artifacts = CrashDiagnosticReportBuilder.build(summary: summaryA)
        let combinedOut = artifacts.sanitizedJSON + "\n" + artifacts.markdownSummary
        XCTAssertFalse(combinedOut.contains("/Users/alice"))
        XCTAssertFalse(combinedOut.contains("alice@example.com"))
        XCTAssertFalse(combinedOut.contains("4340383744"))
        XCTAssertFalse(combinedOut.contains("secret token leak"))
        XCTAssertTrue(combinedOut.contains("[redacted-email]"))
    }

    func testParseIgnoresNon309AndNonAgyPulseReports() throws {
        let nonCrash = try IPSCrashFixtureBuilder.makeSampleIPSData(bugType: "210")
        XCTAssertNil(IPSReportParser.parse(data: nonCrash, fileName: "AgyPulse-2026-12-13-015839.ips"))

        let otherApp = try IPSCrashFixtureBuilder.makeSampleIPSData(appName: "OtherApp")
        XCTAssertNil(IPSReportParser.parse(data: otherApp, fileName: "OtherApp-2026-12-13-015839.ips"))

        XCTAssertTrue(IPSReportParser.isMatchingAgyPulseReportFileName("AgyPulse-2026-12-13-015839.ips"))
        XCTAssertFalse(IPSReportParser.isMatchingAgyPulseReportFileName("AgyPulse-2026-12-13-015839.ips.synced"))
        XCTAssertFalse(IPSReportParser.isMatchingAgyPulseReportFileName("ChatGPT-2026-12-13-015839.ips"))
    }

    func testScanDiagnosticDirectoriesDeduplicatesRetiredSortsNewestAndDropsExpired() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-ips-scan-\(UUID().uuidString)", isDirectory: true)
        let mainDir = tempRoot.appendingPathComponent("DiagnosticReports", isDirectory: true)
        let retiredDir = mainDir.appendingPathComponent("Retired", isDirectory: true)
        try FileManager.default.createDirectory(at: retiredDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let now = Date(timeIntervalSince1970: 1_797_300_000)
        let freshOldURL = retiredDir.appendingPathComponent("AgyPulse-2026-12-12-011458.ips")
        let freshNewURL = mainDir.appendingPathComponent("AgyPulse-2026-12-13-015839.ips")
        let duplicateRetiredURL = retiredDir.appendingPathComponent("AgyPulse-2026-12-13-015839-dup.ips")
        let expiredURL = retiredDir.appendingPathComponent("AgyPulse-2026-11-01-000000.ips")
        let ignoredSyncedURL = mainDir.appendingPathComponent("AgyPulse-2026-12-14-000000.ips.synced")

        try IPSCrashFixtureBuilder.makeSampleIPSData(incidentId: "INC-OLD").write(to: freshOldURL)
        try IPSCrashFixtureBuilder.makeSampleIPSData(incidentId: "INC-NEW").write(to: freshNewURL)
        try IPSCrashFixtureBuilder.makeSampleIPSData(incidentId: "INC-NEW").write(to: duplicateRetiredURL)
        try IPSCrashFixtureBuilder.makeSampleIPSData(incidentId: "INC-EXPIRED").write(to: expiredURL)
        try IPSCrashFixtureBuilder.makeSampleIPSData(incidentId: "INC-SYNCED").write(to: ignoredSyncedURL)

        let fm = FileManager.default
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-3 * 86_400)], ofItemAtPath: freshOldURL.path)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-1 * 86_400)], ofItemAtPath: freshNewURL.path)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-2 * 86_400)], ofItemAtPath: duplicateRetiredURL.path)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-30 * 86_400)], ofItemAtPath: expiredURL.path)

        let scanned = IPSReportParser.scanDiagnosticDirectories([mainDir, retiredDir], maxAgeDays: 14, maxCount: 10, now: now)
        XCTAssertEqual(scanned.map(\.incidentId), ["INC-NEW", "INC-OLD"])
    }
}
