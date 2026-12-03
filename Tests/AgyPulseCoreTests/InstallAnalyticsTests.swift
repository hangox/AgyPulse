import AgyPulseCore
import Foundation
import XCTest

/// 档位 2 匿名统计策略、7 字段载荷与自动禁用保护单元测试
final class InstallAnalyticsTests: XCTestCase {
    private let validHost = "https://analytics.example.com"
    private let validApiKey = "demo-project-key-for-unit-tests"
    private let fixedUUID = "550e8400-e29b-41d4-a716-446655440000"

    private func makeReleaseConfig(
        host: String? = nil,
        apiKey: String? = nil,
        isDebugBuild: Bool = false,
        isUserEnabled: Bool = true,
        isPreviewProcess: Bool = false
    ) -> InstallAnalyticsConfiguration {
        InstallAnalyticsConfiguration(
            host: host ?? validHost,
            apiKey: apiKey ?? validApiKey,
            isDebugBuild: isDebugBuild,
            isUserEnabled: isUserEnabled,
            isPreviewProcess: isPreviewProcess
        )
    }

    private func makeRuntime(
        version: String = "0.7.2",
        build: String = "12",
        arch: String = "arm64",
        osMajor: String = "26",
        locale: String = "zh-Hans-CN"
    ) -> InstallAnalyticsRuntimeContext {
        InstallAnalyticsRuntimeContext(
            appVersion: version,
            build: build,
            arch: arch,
            osMajor: osMajor,
            locale: locale
        )
    }

    func testFirstLaunchTriggersAppInstalledWithSevenFieldsAndNullIP() throws {
        let config = makeReleaseConfig()
        let payload = try XCTUnwrap(
            InstallAnalyticsPolicy.evaluate(
                configuration: config,
                reportedInstallVersion: nil,
                distinctId: fixedUUID,
                runtime: makeRuntime()
            )
        )

        XCTAssertEqual(payload.event, .appInstalled)
        XCTAssertEqual(payload.appId, "agypulse")
        XCTAssertNil(payload.fromVersion)
        XCTAssertNil(payload.toVersion)

        let request = try XCTUnwrap(InstallAnalyticsPolicy.makeCaptureRequest(payload: payload, configuration: config))
        XCTAssertEqual(request.url?.absoluteString, "https://analytics.example.com/capture/")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertFalse(request.httpShouldHandleCookies)

        let bodyData = try XCTUnwrap(request.httpBody)
        let jsonObject = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        XCTAssertEqual(jsonObject["api_key"] as? String, validApiKey)
        XCTAssertEqual(jsonObject["event"] as? String, "app_installed")
        XCTAssertEqual(jsonObject["distinct_id"] as? String, fixedUUID)

        let props = try XCTUnwrap(jsonObject["properties"] as? [String: Any])
        XCTAssertTrue(props["$ip"] is NSNull, "PostHog properties 必须显式包含 $ip: null")
        XCTAssertEqual(props["distinct_id"] as? String, fixedUUID)
        XCTAssertEqual(props["app_id"] as? String, "agypulse")
        XCTAssertEqual(props["app_version"] as? String, "0.7.2")
        XCTAssertEqual(props["build"] as? String, "12")
        XCTAssertEqual(props["arch"] as? String, "arm64")
        XCTAssertEqual(props["os_major"] as? String, "26")
        XCTAssertEqual(props["locale"] as? String, "zh-Hans-CN")
        XCTAssertNil(props["from_version"])
        XCTAssertNil(props["to_version"])
    }

    func testSameVersionEvaluatesToNilWithZeroDailyHeartbeat() {
        let payload = InstallAnalyticsPolicy.evaluate(
            configuration: makeReleaseConfig(),
            reportedInstallVersion: "0.7.2",
            distinctId: fixedUUID,
            runtime: makeRuntime(version: "0.7.2")
        )
        XCTAssertNil(payload)

        // 版本号规范化去掉前导 v 后亦判定为同一版本
        let normalizedSame = InstallAnalyticsPolicy.evaluate(
            configuration: makeReleaseConfig(),
            reportedInstallVersion: "v0.7.2",
            distinctId: fixedUUID,
            runtime: makeRuntime(version: "0.7.2")
        )
        XCTAssertNil(normalizedSame)
    }

    func testUpgradeTriggersAppUpgradedWithFromAndToVersions() throws {
        let config = makeReleaseConfig()
        let payload = try XCTUnwrap(
            InstallAnalyticsPolicy.evaluate(
                configuration: config,
                reportedInstallVersion: "v0.7.1",
                distinctId: fixedUUID,
                runtime: makeRuntime(version: "0.7.2", build: "13", arch: "x86_64")
            )
        )

        XCTAssertEqual(payload.event, .appUpgraded)
        XCTAssertEqual(payload.fromVersion, "0.7.1")
        XCTAssertEqual(payload.toVersion, "0.7.2")
        XCTAssertEqual(payload.arch, "x86_64")

        let body = try payload.encodedPostHogBody(apiKey: validApiKey)
        let jsonObject = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(jsonObject["event"] as? String, "app_upgraded")
        let props = try XCTUnwrap(jsonObject["properties"] as? [String: Any])
        XCTAssertTrue(props["$ip"] is NSNull)
        XCTAssertEqual(props["from_version"] as? String, "0.7.1")
        XCTAssertEqual(props["to_version"] as? String, "0.7.2")
    }

    func testDebugAndInvalidConfigurationAutoDisableProtection() {
        #if DEBUG
        XCTAssertTrue(InstallAnalyticsConfiguration.defaultIsDebugBuild)
        #endif

        let payload = InstallAnalyticsPayload(
            event: .appInstalled,
            distinctId: fixedUUID,
            appVersion: "0.7.2",
            build: "12",
            arch: "arm64",
            osMajor: "26",
            locale: "en"
        )
        let blockedConfigs: [InstallAnalyticsConfiguration] = [
            makeReleaseConfig(isDebugBuild: true),
            makeReleaseConfig(isUserEnabled: false),
            makeReleaseConfig(isPreviewProcess: true),
            makeReleaseConfig(host: ""),
            makeReleaseConfig(host: "   "),
            makeReleaseConfig(host: "http://analytics.example.com"),
            makeReleaseConfig(apiKey: ""),
            makeReleaseConfig(apiKey: "   "),
            InstallAnalyticsConfiguration.fromBundle(.main, isUserEnabled: true, isDebugBuild: false),
        ]

        for config in blockedConfigs {
            XCTAssertFalse(config.canReport)
            XCTAssertNil(
                InstallAnalyticsPolicy.evaluate(
                    configuration: config,
                    reportedInstallVersion: nil,
                    distinctId: fixedUUID,
                    runtime: makeRuntime()
                )
            )
            XCTAssertNil(InstallAnalyticsPolicy.makeCaptureRequest(payload: payload, configuration: config))
        }
    }

    func testCaptureURLAndRuntimeContextNormalization() {
        XCTAssertEqual(
            InstallAnalyticsPolicy.makeCaptureURL(host: "https://analytics.example.com/")?.absoluteString,
            "https://analytics.example.com/capture/"
        )
        XCTAssertEqual(
            InstallAnalyticsPolicy.makeCaptureURL(host: "https://analytics.example.com/ingest")?.absoluteString,
            "https://analytics.example.com/ingest/capture/"
        )
        XCTAssertEqual(
            InstallAnalyticsPolicy.makeCaptureURL(host: "http://127.0.0.1:8080")?.absoluteString,
            "http://127.0.0.1:8080/capture/"
        )

        let runtime = InstallAnalyticsRuntimeContext.current()
        XCTAssertFalse(runtime.appVersion.isEmpty)
        XCTAssertFalse(runtime.build.isEmpty)
        XCTAssertTrue(["arm64", "x86_64"].contains(runtime.arch))
        XCTAssertNotNil(Int(runtime.osMajor))
        XCTAssertEqual(
            InstallAnalyticsRuntimeContext.resolvedAnonymousLocale(
                preferredLanguages: ["zh_Hans_CN@calendar=gregorian"],
                fallbackIdentifier: "en_US"
            ),
            "zh-Hans-CN"
        )
    }
}
