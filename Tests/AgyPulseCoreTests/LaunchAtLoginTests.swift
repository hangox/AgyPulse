import Foundation
import XCTest
@testable import AgyPulseCore

/// LaunchAtLoginEvaluator 应用包环境识别与 SMAppService 状态映射单元测试
final class LaunchAtLoginTests: XCTestCase {
    func testValidAppBundleDetection() {
        let appURL = URL(fileURLWithPath: "/Applications/AgyPulse.app")
        XCTAssertTrue(
            LaunchAtLoginEvaluator.isValidAppBundle(
                bundleURL: appURL,
                bundleIdentifier: "com.hangox.AgyPulse"
            )
        )

        // 裸二进制调试路径（如 swift run .build/debug/AgyPulse）必须识别为非 .app 环境
        let debugBinURL = URL(fileURLWithPath: "/tmp/.build/debug/AgyPulse")
        XCTAssertFalse(
            LaunchAtLoginEvaluator.isValidAppBundle(
                bundleURL: debugBinURL,
                bundleIdentifier: "com.hangox.AgyPulse"
            )
        )

        // 缺少合法 Bundle Identifier 时安全拒绝
        XCTAssertFalse(
            LaunchAtLoginEvaluator.isValidAppBundle(
                bundleURL: appURL,
                bundleIdentifier: "   "
            )
        )
    }

    func testServiceStatusRawValueMappingAndTitles() {
        XCTAssertEqual(
            LaunchAtLoginEvaluator.mapServiceStatusRawValue(1, isAppBundle: false),
            .unavailableInDevMode
        )
        XCTAssertEqual(
            LaunchAtLoginEvaluator.mapServiceStatusRawValue(0, isAppBundle: true),
            .disabled
        )
        XCTAssertEqual(
            LaunchAtLoginEvaluator.mapServiceStatusRawValue(1, isAppBundle: true),
            .enabled
        )
        XCTAssertEqual(
            LaunchAtLoginEvaluator.mapServiceStatusRawValue(2, isAppBundle: true),
            .requiresApproval
        )
        XCTAssertEqual(
            LaunchAtLoginEvaluator.mapServiceStatusRawValue(3, isAppBundle: true),
            .disabled
        )

        XCTAssertEqual(
            LaunchAtLoginEvaluator.menuTitle(for: .enabled),
            "开机自启（已开启）"
        )
        XCTAssertEqual(
            LaunchAtLoginEvaluator.menuTitle(for: .unavailableInDevMode),
            "开机自启（需从 .app 启动）"
        )
        XCTAssertEqual(
            LaunchAtLoginEvaluator.statusDetail(for: .disabled, lastNotice: "自定义提示"),
            "自定义提示"
        )
    }
}
