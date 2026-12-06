import Foundation

/// 输入框状态条轮询档位（兼顾键鼠实时跟随、退出最大化短窗恢复与静置低功耗）
public enum ComposerStatusBarPollCadence: Equatable, Sendable {
    case fast
    case unavailableRecovery
    case foregroundIdle
    case backgroundIdle
    case unfocusedIdle
}

/// 轮询档位决策输入上下文
public struct ComposerStatusBarPollContext: Equatable, Sendable {
    public let nowUptime: TimeInterval
    public let hotTrackingUntilUptime: TimeInterval
    public let unavailableRecoveryUntilUptime: TimeInterval
    public let isHostActive: Bool
    public let isHostWindowTransitioning: Bool
    public let hasResolvedLayout: Bool

    public init(
        nowUptime: TimeInterval,
        hotTrackingUntilUptime: TimeInterval,
        unavailableRecoveryUntilUptime: TimeInterval,
        isHostActive: Bool,
        isHostWindowTransitioning: Bool,
        hasResolvedLayout: Bool
    ) {
        self.nowUptime = nowUptime
        self.hotTrackingUntilUptime = hotTrackingUntilUptime
        self.unavailableRecoveryUntilUptime = unavailableRecoveryUntilUptime
        self.isHostActive = isHostActive
        self.isHostWindowTransitioning = isHostWindowTransitioning
        self.hasResolvedLayout = hasResolvedLayout
    }
}

/// 纯决策器：覆盖退出最大化辅助面板与胶囊恢复期的高频短窗轮询及防抖节流
public enum ComposerStatusBarRecoveryPolicy: Sendable {
    public static let fastPollInterval: TimeInterval = 1.0 / 30.0
    public static let unavailableRecoveryPollInterval: TimeInterval = 0.15
    public static let idlePollInterval: TimeInterval = 1.20
    public static let backgroundIdlePollInterval: TimeInterval = 2.00
    public static let unfocusedIdlePollInterval: TimeInterval = 5.00
    /// 退出最大化/折叠胶囊后允许高响应恢复的窗口时长（覆盖 Electron 布局过渡，确保 <= 1.0s 回归）
    public static let unavailableRecoveryWindowSec: TimeInterval = 1.60
    /// 连续 AXLayoutChanged 流式触发时重臂恢复窗口的冷却时长，避免后台持续输出期间长时间保持高频轮询
    public static let layoutRecoveryArmCooldownSec: TimeInterval = 1.80

    /// 根据当前活跃态、布局就绪态与恢复窗口选择轮询档位
    public static func resolvePollCadence(context: ComposerStatusBarPollContext) -> ComposerStatusBarPollCadence {
        if context.nowUptime < context.hotTrackingUntilUptime {
            return .fast
        }
        guard context.isHostActive else {
            return context.isHostWindowTransitioning ? .fast : .unfocusedIdle
        }
        if !context.hasResolvedLayout && context.nowUptime < context.unavailableRecoveryUntilUptime {
            return .unavailableRecovery
        }
        return .foregroundIdle
    }

    /// 返回各轮询档位对应的 Timer 间隔（秒）
    public static func interval(for cadence: ComposerStatusBarPollCadence) -> TimeInterval {
        switch cadence {
        case .fast:
            return fastPollInterval
        case .unavailableRecovery:
            return unavailableRecoveryPollInterval
        case .foregroundIdle:
            return idlePollInterval
        case .backgroundIdle:
            return backgroundIdlePollInterval
        case .unfocusedIdle:
            return unfocusedIdlePollInterval
        }
    }

    /// 判断 `AXLayoutChanged` 是否应在「无可用布局等待恢复」状态下重臂短窗恢复轮询
    public static func shouldArmUnavailableRecoveryFromLayoutEvent(
        hasResolvedLayout: Bool,
        nowUptime: TimeInterval,
        lastLayoutArmUptime: TimeInterval
    ) -> Bool {
        guard !hasResolvedLayout else { return false }
        return lastLayoutArmUptime <= 0 || (nowUptime - lastLayoutArmUptime) >= layoutRecoveryArmCooldownSec
    }

    /// 判断前台组合键（如 `Shift+Cmd+M` 切换面板最大化）是否应启动无布局恢复窗（不读取任何键码）
    public static func shouldArmUnavailableRecoveryFromKeyShortcut(
        hasResolvedLayout: Bool,
        isFrontmostHostApp: Bool
    ) -> Bool {
        !hasResolvedLayout && isFrontmostHostApp
    }
}
