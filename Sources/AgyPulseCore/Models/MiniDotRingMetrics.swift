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

/// 基于 BT.709 相对亮度与迟滞死区实现水滴底层自动反色判断（无 AppKit/ScreenCaptureKit 依赖，可纯单测）
public enum BackdropContrastEvaluator {
    /// 低于该亮度阈值切换为暗底白字模式
    public static let darkThreshold: Double = 0.44
    /// 高于该亮度阈值切换为亮底黑字模式（中间 0.44...0.56 为防闪烁迟滞死区）
    public static let lightThreshold: Double = 0.56

    /// 计算 sRGB 归一化颜色的 BT.709 感知相对亮度
    public static func relativeLuminance(red: Double, green: Double, blue: Double) -> Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// 统计 premultiplied RGBA8 像素缓冲区的有效不透明区域平均相对亮度；跳过低不透明度像素，有效像素为 0 返回 nil
    public static func averageLuminance(rgba8Bytes: UnsafeBufferPointer<UInt8>) -> Double? {
        let pixelCount = rgba8Bytes.count / 4
        guard pixelCount > 0 else { return nil }

        var totalLuminance = 0.0
        var validPixelCount = 0
        for offset in stride(from: 0, to: pixelCount * 4, by: 4) {
            let alphaByte = rgba8Bytes[offset + 3]
            // 跳过低不透明度像素（如窗口圆角外空白区），避免 (0,0,0,0) 拉低采样亮度
            guard alphaByte >= 128 else { continue }
            let alpha = Double(alphaByte)
            let r = min(1.0, Double(rgba8Bytes[offset]) / alpha)
            let g = min(1.0, Double(rgba8Bytes[offset + 1]) / alpha)
            let b = min(1.0, Double(rgba8Bytes[offset + 2]) / alpha)
            totalLuminance += relativeLuminance(red: r, green: g, blue: b)
            validPixelCount += 1
        }
        guard validPixelCount > 0 else { return nil }
        return totalLuminance / Double(validPixelCount)
    }

    /// 计算采样目标与 Antigravity 宿主窗口交集后，在目标显示器局部坐标系中的有效抓拍矩形
    public static func hostLocalSampleRect(
        targetQuartzRect: CGRect,
        hostWindowQuartzRect: CGRect,
        displayQuartzRect: CGRect
    ) -> CGRect? {
        let hostOverlap = targetQuartzRect.intersection(hostWindowQuartzRect)
        guard !hostOverlap.isNull, hostOverlap.width >= 2, hostOverlap.height >= 2 else {
            return nil
        }
        let localRect = CGRect(
            x: hostOverlap.minX - displayQuartzRect.minX,
            y: hostOverlap.minY - displayQuartzRect.minY,
            width: hostOverlap.width,
            height: hostOverlap.height
        ).intersection(CGRect(origin: .zero, size: displayQuartzRect.size))
        guard !localRect.isNull, localRect.width >= 2, localRect.height >= 2 else {
            return nil
        }
        return localRect
    }

    /// 按采样区域实际宽高比计算无 letterbox 黑边失真的下采样像素尺寸（最短边至少 8px，最长边封顶 256px）
    public static func samplePixelSize(
        forAspectSize size: CGSize,
        minShortSide: Int = 8,
        maxLongSide: Int = 256
    ) -> (width: Int, height: Int) {
        let shortSide = max(4, minShortSide)
        let longLimit = max(shortSide, maxLongSide)
        guard size.width > 0, size.height > 0 else {
            return (shortSide, shortSide)
        }
        if size.width >= size.height {
            let ratio = size.width / size.height
            let width = min(longLimit, max(shortSide, Int((Double(shortSide) * ratio).rounded())))
            return (width, shortSide)
        }
        let ratio = size.height / size.width
        let height = min(longLimit, max(shortSide, Int((Double(shortSide) * ratio).rounded())))
        return (shortSide, height)
    }

    /// 结合用户偏好、实时屏幕采样亮度、宿主应用主题配置与系统外观，解析水滴当前是否处于深色底板之上
    public static func resolveDarkBackdrop(
        mode: DropletContrastMode,
        sampledLuminance: Double?,
        hostTheme: AntigravityThemeSnapshot? = nil,
        systemIsDark: Bool,
        previousIsDark: Bool
    ) -> Bool {
        switch mode {
        case .darkBackdrop:
            return true
        case .lightBackdrop:
            return false
        case .auto:
            if let luminance = sampledLuminance {
                return resolveLuminanceWithHysteresis(luminance, previousIsDark: previousIsDark)
            }
            if let hostTheme {
                return resolveFromHostTheme(hostTheme, systemIsDark: systemIsDark, previousIsDark: previousIsDark)
            }
            return systemIsDark
        }
    }

    private static func resolveLuminanceWithHysteresis(_ luminance: Double, previousIsDark: Bool) -> Bool {
        if luminance < darkThreshold { return true }
        if luminance > lightThreshold { return false }
        return previousIsDark
    }

    private static func resolveFromHostTheme(
        _ hostTheme: AntigravityThemeSnapshot,
        systemIsDark: Bool,
        previousIsDark: Bool
    ) -> Bool {
        switch hostTheme.themeMode {
        case .dark:
            return true
        case .light:
            return false
        case .inheritSystem:
            return systemIsDark
        case .unknown:
            if let surfaceLum = hostTheme.surfaceBackgroundLuminance {
                return resolveLuminanceWithHysteresis(surfaceLum, previousIsDark: previousIsDark)
            }
            return systemIsDark
        }
    }
}
