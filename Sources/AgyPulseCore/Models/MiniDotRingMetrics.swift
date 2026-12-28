import CoreGraphics
import Foundation

/// 上下文占用警戒等级（决定最外围发丝弧的语义配色）
public enum ContextRingSeverity: String, Codable, Equatable, Sendable {
    /// 正常充裕区间（< 70%）
    case normal
    /// 偏高注意区间（70% ..< 85%）
    case elevated
    /// 高危接近上限（>= 85%）
    case critical
}

/// 3D 水滴 MiniDot 的实时展示快照模型
public struct MiniDotRingDisplay: Equatable, Sendable {
    /// 归一化上下文占用比例（0.0 ... 1.0）
    public let contextRatio: Double
    /// 当前分母上下文上限（Token 数）
    public let contextCapTokens: Int
    /// 上下文警戒等级
    public let severity: ContextRingSeverity
    /// 球心大号生成速率文本（如 "115"、"8.4"、"–"）
    public let primaryText: String
    /// 可选次级小字单位（开启单位时为 "t/s"，其余为 nil）
    public let unitText: String?
    /// 当前会话实时活动状态
    public let activityState: LiveActivityState
    /// 是否激活运行脉冲态（思考 / 工具 / 流式）
    public let isAnimatedPulse: Bool

    public init(
        contextRatio: Double,
        contextCapTokens: Int,
        severity: ContextRingSeverity,
        primaryText: String,
        unitText: String?,
        activityState: LiveActivityState,
        isAnimatedPulse: Bool
    ) {
        self.contextRatio = contextRatio
        self.contextCapTokens = contextCapTokens
        self.severity = severity
        self.primaryText = primaryText
        self.unitText = unitText
        self.activityState = activityState
        self.isAnimatedPulse = isAnimatedPulse
    }
}

/// 将实时遥测快照转换为 3D 水滴发丝环与球心读数
public enum MiniDotRingEvaluator {
    public static let practicalCapTokens = 500_000
    public static let largeWindowCapTokens = 1_000_000
    public static let standardWindowCapTokens = 200_000

    /// 按模型名与配置模式计算上下文分母上限（委托给指定宿主计算策略）
    public static func contextCapTokens(
        for modelName: String,
        mode: ContextRingCapMode,
        reportedContextWindowTokens: Int? = nil,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared
    ) -> Int {
        var dummyStats = ConversationStatsSnapshot.empty()
        dummyStats.contextWindowTokens = reportedContextWindowTokens
        return metricsPolicy.contextCapTokens(for: dummyStats, modelName: modelName, mode: mode, overrideMode: nil)
    }

    /// 按模型返回自动压缩触发水位（委托给指定宿主计算策略）
    public static func autoCompactTokens(
        for modelName: String,
        capTokens: Int,
        reportedContextWindowTokens: Int? = nil,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared
    ) -> Int {
        var dummyStats = ConversationStatsSnapshot.empty()
        dummyStats.contextWindowTokens = reportedContextWindowTokens
        return metricsPolicy.autoCompactTokens(for: dummyStats, modelName: modelName, capTokens: capTokens)
    }

    /// 评估生成当前步数、实时活动及偏好对应的水滴展示模型
    public static func evaluate(
        stats: ConversationStatsSnapshot,
        preferences: DropletDisplayPreferences,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared
    ) -> MiniDotRingDisplay {
        let cap = metricsPolicy.contextCapTokens(
            for: stats,
            modelName: stats.activeModel,
            mode: preferences.contextCapMode,
            overrideMode: nil
        )
        let rawRatio: Double = (stats.totalSteps > 0 && cap > 0)
            ? Double(stats.summary.latestContextTokens) / Double(cap)
            : 0.0
        let contextRatio = min(max(rawRatio, 0.0), 1.0)

        let severity: ContextRingSeverity
        if contextRatio >= 0.85 {
            severity = .critical
        } else if contextRatio >= 0.70 {
            severity = .elevated
        } else {
            severity = .normal
        }

        let activity = stats.liveActivity
        let isAnimatedPulse = activity.state != .idle

        let (primaryText, unitText) = resolvePrimaryDisplay(
            stats: stats,
            activity: activity,
            preferences: preferences
        )

        return MiniDotRingDisplay(
            contextRatio: contextRatio,
            contextCapTokens: cap,
            severity: severity,
            primaryText: primaryText,
            unitText: unitText,
            activityState: activity.state,
            isAnimatedPulse: isAnimatedPulse
        )
    }

    private static func resolvePrimaryDisplay(
        stats: ConversationStatsSnapshot,
        activity: LiveActivity,
        preferences: DropletDisplayPreferences
    ) -> (primaryText: String, unitText: String?) {
        if activity.state == .compacting {
            let compactLabel = L10n.tr("压缩", en: "Cmp")
            if activity.elapsedSec >= 1.0 {
                return ("\(Int(activity.elapsedSec.rounded()))s", compactLabel)
            }
            return (compactLabel, nil)
        }
        guard stats.totalSteps > 0 else {
            return ("–", nil)
        }
        let effectiveTps = stats.summary.latestStreamTps > 0
            ? stats.summary.latestStreamTps
            : stats.summary.latestE2eTps
        guard effectiveTps > 0 else {
            return ("–", nil)
        }
        let primaryText = effectiveTps >= 10.0
            ? String(Int(effectiveTps.rounded()))
            : String(format: "%.1f", effectiveTps)
        let unitText = preferences.showSpeedUnit ? "t/s" : nil
        return (primaryText, unitText)
    }
}

/// 解析宿主本地主题。自定义配色的亮度来自配置中的颜色值。
public enum BackdropContrastEvaluator {
    /// 计算 sRGB 归一化颜色的 BT.709 感知相对亮度
    public static func relativeLuminance(red: Double, green: Double, blue: Double) -> Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// 手动选择始终优先。自动模式只读宿主主题，缺少明确主题和可用配色时跟随系统。
    public static func resolveDarkBackdrop(
        mode: DropletContrastMode,
        hostTheme: AntigravityThemeSnapshot? = nil,
        systemIsDark: Bool
    ) -> Bool {
        switch mode {
        case .darkBackdrop: return true
        case .lightBackdrop: return false
        case .auto: return automaticAppearance(hostTheme, systemIsDark: systemIsDark)
        }
    }

    private static func automaticAppearance(_ hostTheme: AntigravityThemeSnapshot?, systemIsDark: Bool) -> Bool {
        guard let hostTheme else { return systemIsDark }
        switch hostTheme.themeMode {
        case .dark: return true
        case .light: return false
        case .inheritSystem: return systemIsDark
        case .unknown:
            // 本地自定义配色在中间亮度区间时，避免沿用上次手动选择的外观。
            guard let value = hostTheme.surfaceBackgroundLuminance else { return systemIsDark }
            if value < 0.44 { return true }
            if value > 0.56 { return false }
            return systemIsDark
        }
    }
}
