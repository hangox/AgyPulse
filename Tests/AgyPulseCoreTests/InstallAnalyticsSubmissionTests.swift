import AgyPulseCore
import Foundation
import XCTest

/// 线程安全计数与请求捕获盒（仅供单元测试记录传输回调）
private final class CapturedAnalyticsRequests: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []

    func append(_ request: URLRequest) {
        lock.withLock {
            requests.append(request)
        }
    }

    var count: Int {
        lock.withLock { requests.count }
    }
}

/// 档位 2 匿名统计失败补发、UserDefaults 持久化、开关停发与 ID 重置全链路单元测试
final class InstallAnalyticsSubmissionTests: XCTestCase {
    private let validHost = "https://analytics.example.com"
    private let validApiKey = "demo-project-key-for-unit-tests"

    private func makeReleaseConfig(isUserEnabled: Bool = true) -> InstallAnalyticsConfiguration {
        InstallAnalyticsConfiguration(
            host: validHost,
            apiKey: validApiKey,
            isDebugBuild: false,
            isUserEnabled: isUserEnabled,
            isPreviewProcess: false
        )
    }

    private func makeRuntime(version: String = "0.7.2", build: String = "12") -> InstallAnalyticsRuntimeContext {
        InstallAnalyticsRuntimeContext(
            appVersion: version,
            build: build,
            arch: "arm64",
            osMajor: "26",
            locale: "zh-Hans"
        )
    }

    private func makeIsolatedDefaults() throws -> (UserDefaults, String) {
        let suiteName = "com.hangox.AgyPulse.tests.analytics.store.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        return (defaults, suiteName)
    }

    func testFailedSubmissionRetriesNextLaunchAndMutesOnceSucceeded() async throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = InstallAnalyticsStore(userDefaults: defaults)
        let config = makeReleaseConfig()
        let runtime = makeRuntime(version: "0.7.2")
        let captureBox = CapturedAnalyticsRequests()

        // 1. 网络超时失败：绝不写入已报版本
        let timedOut = await InstallAnalyticsPolicy.submitIfNeeded(
            configuration: config,
            store: store,
            runtime: runtime
        ) { request in
            captureBox.append(request)
            throw URLError(.timedOut)
        }
        XCTAssertNil(timedOut)
        XCTAssertNil(store.loadReportedInstallVersion())
        XCTAssertEqual(captureBox.count, 1)

        // 2. 服务端 500 失败：仍未记录，等待下一次启动补发
        let serverError = await InstallAnalyticsPolicy.submitIfNeeded(
            configuration: config,
            store: store,
            runtime: runtime
        ) { request in
            captureBox.append(request)
            return HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)
        }
        XCTAssertNil(serverError)
        XCTAssertNil(store.loadReportedInstallVersion())
        XCTAssertEqual(captureBox.count, 2)

        // 3. 补发成功（HTTP 200）：立刻持久化并在此后同版本重启静音
        let succeeded = await InstallAnalyticsPolicy.submitIfNeeded(
            configuration: config,
            store: store,
            runtime: runtime
        ) { request in
            captureBox.append(request)
            return HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
        }
        XCTAssertEqual(succeeded, .appInstalled)
        XCTAssertEqual(store.loadReportedInstallVersion(), "0.7.2")
        XCTAssertEqual(captureBox.count, 3)

        let muted = await InstallAnalyticsPolicy.submitIfNeeded(
            configuration: config,
            store: store,
            runtime: runtime
        ) { request in
            captureBox.append(request)
            return HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
        }
        XCTAssertNil(muted)
        XCTAssertEqual(captureBox.count, 3)
    }

    func testUpgradeSubmissionUpdatesPersistedVersionThenMutes() async throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = InstallAnalyticsStore(userDefaults: defaults)
        store.saveReportedInstallVersion("0.7.1")
        let config = makeReleaseConfig()
        let captureBox = CapturedAnalyticsRequests()

        let upgraded = await InstallAnalyticsPolicy.submitIfNeeded(
            configuration: config,
            store: store,
            runtime: makeRuntime(version: "0.7.2", build: "13")
        ) { request in
            captureBox.append(request)
            return HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
        }
        XCTAssertEqual(upgraded, .appUpgraded)
        XCTAssertEqual(store.loadReportedInstallVersion(), "0.7.2")
        XCTAssertEqual(captureBox.count, 1)

        // 升级后再次重启同一版本，0 网络请求
        let repeated = await InstallAnalyticsPolicy.submitIfNeeded(
            configuration: config,
            store: store,
            runtime: makeRuntime(version: "0.7.2", build: "13")
        ) { request in
            captureBox.append(request)
            return HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
        }
        XCTAssertNil(repeated)
        XCTAssertEqual(captureBox.count, 1)
    }

    func testUserDisableBlocksSubmissionUntilReenabled() async throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = InstallAnalyticsStore(userDefaults: defaults)
        XCTAssertTrue(store.isEnabled)
        store.setEnabled(false)
        XCTAssertFalse(store.isEnabled)

        let captureBox = CapturedAnalyticsRequests()
        let blocked = await InstallAnalyticsPolicy.submitIfNeeded(
            configuration: makeReleaseConfig(isUserEnabled: store.isEnabled),
            store: store,
            runtime: makeRuntime()
        ) { request in
            captureBox.append(request)
            return HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
        }
        XCTAssertNil(blocked)
        XCTAssertEqual(captureBox.count, 0)
        XCTAssertNil(store.currentDistinctId())

        // 重新开启后因为之前未成功发送过，自动补发一次 app_installed
        store.setEnabled(true)
        let resumed = await InstallAnalyticsPolicy.submitIfNeeded(
            configuration: makeReleaseConfig(isUserEnabled: store.isEnabled),
            store: store,
            runtime: makeRuntime()
        ) { request in
            captureBox.append(request)
            return HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
        }
        XCTAssertEqual(resumed, .appInstalled)
        XCTAssertEqual(captureBox.count, 1)
    }

    func testResetDistinctIdRegeneratesUUIDv4AndPreservesReportedVersion() throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = InstallAnalyticsStore(userDefaults: defaults)
        let firstId = store.loadOrCreateDistinctId()
        XCTAssertTrue(InstallAnalyticsPolicy.isValidUUIDv4(firstId))
        XCTAssertEqual(store.loadOrCreateDistinctId(), firstId)

        store.saveReportedInstallVersion("0.7.2")
        let resetId = store.resetDistinctId()
        XCTAssertTrue(InstallAnalyticsPolicy.isValidUUIDv4(resetId))
        XCTAssertNotEqual(resetId, firstId)
        XCTAssertEqual(store.currentDistinctId(), resetId)
        XCTAssertEqual(store.loadReportedInstallVersion(), "0.7.2")

        XCTAssertNil(
            InstallAnalyticsPolicy.evaluate(
                configuration: makeReleaseConfig(),
                reportedInstallVersion: store.loadReportedInstallVersion(),
                distinctId: resetId,
                runtime: makeRuntime(version: "0.7.2")
            )
        )
    }
}
