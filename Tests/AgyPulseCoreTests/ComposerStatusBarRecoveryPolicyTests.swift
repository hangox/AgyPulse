import XCTest
@testable import AgyPulseCore

/// 退出最大化辅助面板与胶囊恢复期高频短窗轮询策略单测
final class ComposerStatusBarRecoveryPolicyTests: XCTestCase {
    func testUnavailableRecoveryCadenceEntersFastShortWindowAndDropsToIdleAfterResolveOrExpiry() {
        let now: TimeInterval = 100.0
        let recoveryUntil = now + ComposerStatusBarRecoveryPolicy.unavailableRecoveryWindowSec

        // 1. 刚触发退出最大化且布局尚不可用：启用 150ms 短窗恢复档位
        let activeRecovery = ComposerStatusBarRecoveryPolicy.resolvePollCadence(
            context: ComposerStatusBarPollContext(
                nowUptime: now + 0.70,
                hotTrackingUntilUptime: now + 0.60,
                unavailableRecoveryUntilUptime: recoveryUntil,
                isHostActive: true,
                isHostWindowTransitioning: false,
                hasResolvedLayout: false
            )
        )
        XCTAssertEqual(activeRecovery, .unavailableRecovery)
        XCTAssertLessThanOrEqual(ComposerStatusBarRecoveryPolicy.interval(for: activeRecovery), 0.20)

        // 2. 一旦状态条恢复落位（hasResolvedLayout == true），即使恢复窗未过期也立即回到稳态
        let recovered = ComposerStatusBarRecoveryPolicy.resolvePollCadence(
            context: ComposerStatusBarPollContext(
                nowUptime: now + 0.70,
                hotTrackingUntilUptime: now + 0.60,
                unavailableRecoveryUntilUptime: recoveryUntil,
                isHostActive: true,
                isHostWindowTransitioning: false,
                hasResolvedLayout: true
            )
        )
        XCTAssertEqual(recovered, .foregroundIdle)

        // 3. 恢复窗过期后自动回落至 1.20s 前台稳态，不持续占用 CPU
        let expired = ComposerStatusBarRecoveryPolicy.resolvePollCadence(
            context: ComposerStatusBarPollContext(
                nowUptime: recoveryUntil + 0.01,
                hotTrackingUntilUptime: now + 0.60,
                unavailableRecoveryUntilUptime: recoveryUntil,
                isHostActive: true,
                isHostWindowTransitioning: false,
                hasResolvedLayout: false
            )
        )
        XCTAssertEqual(expired, .foregroundIdle)
    }

    func testLayoutAndKeyShortcutRecoveryArmGuardsRespectCooldownAndForegroundState() {
        // AXLayoutChanged 仅在无可用布局且超出冷却期时重臂恢复窗，防止流式输出无限续命
        XCTAssertTrue(
            ComposerStatusBarRecoveryPolicy.shouldArmUnavailableRecoveryFromLayoutEvent(
                hasResolvedLayout: false,
                nowUptime: 10.0,
                lastLayoutArmUptime: 0
            )
        )
        XCTAssertFalse(
            ComposerStatusBarRecoveryPolicy.shouldArmUnavailableRecoveryFromLayoutEvent(
                hasResolvedLayout: false,
                nowUptime: 10.5,
                lastLayoutArmUptime: 10.0
            )
        )
        XCTAssertTrue(
            ComposerStatusBarRecoveryPolicy.shouldArmUnavailableRecoveryFromLayoutEvent(
                hasResolvedLayout: false,
                nowUptime: 11.8,
                lastLayoutArmUptime: 10.0
            )
        )
        XCTAssertFalse(
            ComposerStatusBarRecoveryPolicy.shouldArmUnavailableRecoveryFromLayoutEvent(
                hasResolvedLayout: true,
                nowUptime: 20.0,
                lastLayoutArmUptime: 0
            )
        )

        // 快捷键（如 Shift+Cmd+M）仅在前台宿主且等待恢复时触发
        XCTAssertTrue(
            ComposerStatusBarRecoveryPolicy.shouldArmUnavailableRecoveryFromKeyShortcut(
                hasResolvedLayout: false,
                isFrontmostHostApp: true
            )
        )
        XCTAssertFalse(
            ComposerStatusBarRecoveryPolicy.shouldArmUnavailableRecoveryFromKeyShortcut(
                hasResolvedLayout: true,
                isFrontmostHostApp: true
            )
        )
        XCTAssertFalse(
            ComposerStatusBarRecoveryPolicy.shouldArmUnavailableRecoveryFromKeyShortcut(
                hasResolvedLayout: false,
                isFrontmostHostApp: false
            )
        )
    }

    func testUnfocusedHostRemainsUnfocusedIdleWhenNotTransitioning() {
        let cadence = ComposerStatusBarRecoveryPolicy.resolvePollCadence(
            context: ComposerStatusBarPollContext(
                nowUptime: 50.0,
                hotTrackingUntilUptime: 40.0,
                unavailableRecoveryUntilUptime: 60.0,
                isHostActive: false,
                isHostWindowTransitioning: false,
                hasResolvedLayout: false
            )
        )
        XCTAssertEqual(cadence, .unfocusedIdle)
    }
}
