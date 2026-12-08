import CoreGraphics
import Foundation

/// 支持单色十六进制或浅/深双外观自动切换的颜色定义（`"hex"` 或 `{"light": "...", "dark": "..."}`）
public struct ComposerStatusBarAdaptiveHex: Codable, Equatable, Sendable {
    public let light: String
    public let dark: String

    private enum CodingKeys: String, CodingKey {
        case light
        case dark
    }

    public init(light: String, dark: String) {
        self.light = light
        self.dark = dark
    }

    public init(single hex: String) {
        self.light = hex
        self.dark = hex
    }

    public init(from decoder: Decoder) throws {
        if let singleContainer = try? decoder.singleValueContainer(),
           let hex = try? singleContainer.decode(String.self) {
            let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            self.light = clean
            self.dark = clean
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let lightRaw = try container.decodeIfPresent(String.self, forKey: .light)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let darkRaw = try container.decodeIfPresent(String.self, forKey: .dark)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let resolvedLight = lightRaw ?? darkRaw, !resolvedLight.isEmpty else {
            throw DecodingError.dataCorruptedError(
                forKey: .light,
                in: container,
                debugDescription: "颜色对象至少需要提供 light 或 dark 十六进制色值"
            )
        }
        self.light = resolvedLight
        self.dark = (darkRaw?.isEmpty == false ? darkRaw : nil) ?? resolvedLight
    }

    public func encode(to encoder: Encoder) throws {
        if light == dark {
            var container = encoder.singleValueContainer()
            try container.encode(light)
        } else {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(light, forKey: .light)
            try container.encode(dark, forKey: .dark)
        }
    }

    /// 按宿主背景深浅返回最终生效的十六进制字符串
    public func resolvedHex(isDark: Bool) -> String {
        isDark ? dark : light
    }
}

/// 状态条当前使用的渲染来源
public enum ComposerStatusBarRenderSource: Equatable, Sendable {
    case builtInDefault
    case declarativeJSON
    case externalCommand
    case fallbackFromError(String)
}

/// 状态条布局与视觉外观参数（已夹紧到安全展示边界）
public struct ComposerStatusBarStyleSpec: Equatable, Sendable {
    public static let maxAllowedWidth: CGFloat = 2400
    public static let defaultMatchedMaxWidth: CGFloat = 2400
    /// 左侧活跃状态核心圆点的基准直径（pt）
    public static let activityDotBaseDiameter: CGFloat = 6.0
    /// 左侧活跃状态圆点包含呼吸光晕与扩散外环的基准画布边长（pt）
    public static let activityDotBaseCanvasSize: CGFloat = 14.0

    public var rowHeight: CGFloat
    public var rowSpacing: CGFloat
    public var verticalPadding: CGFloat
    public var cornerRadius: CGFloat
    public var horizontalPadding: CGFloat
    public var itemSpacing: CGFloat
    public var fontSize: CGFloat
    public var labelFontSize: CGFloat
    public var detailFontSize: CGFloat
    public var showActivityDot: Bool
    public var showDividers: Bool
    public var maxWidth: CGFloat
    public var uiScale: CGFloat
    public var backgroundTintHex: ComposerStatusBarAdaptiveHex?
    public var borderTintHex: ComposerStatusBarAdaptiveHex?

    public static let defaultStyle = ComposerStatusBarStyleSpec(
        rowHeight: 26,
        rowSpacing: 2,
        verticalPadding: 4,
        cornerRadius: 9,
        horizontalPadding: 10,
        itemSpacing: 7,
        fontSize: 10.5,
        labelFontSize: 10,
        detailFontSize: 9.5,
        showActivityDot: true,
        showDividers: true,
        maxWidth: defaultMatchedMaxWidth,
        uiScale: 1.0,
        backgroundTintHex: nil,
        borderTintHex: nil
    )

    public init(
        rowHeight: CGFloat = 26,
        rowSpacing: CGFloat = 2,
        verticalPadding: CGFloat = 4,
        cornerRadius: CGFloat = 9,
        horizontalPadding: CGFloat = 10,
        itemSpacing: CGFloat = 7,
        fontSize: CGFloat = 10.5,
        labelFontSize: CGFloat = 10,
        detailFontSize: CGFloat = 9.5,
        showActivityDot: Bool = true,
        showDividers: Bool = true,
        maxWidth: CGFloat = ComposerStatusBarStyleSpec.defaultMatchedMaxWidth,
        uiScale: CGFloat = 1.0,
        backgroundTintHex: ComposerStatusBarAdaptiveHex? = nil,
        borderTintHex: ComposerStatusBarAdaptiveHex? = nil
    ) {
        self.rowHeight = rowHeight
        self.rowSpacing = rowSpacing
        self.verticalPadding = verticalPadding
        self.cornerRadius = cornerRadius
        self.horizontalPadding = horizontalPadding
        self.itemSpacing = itemSpacing
        self.fontSize = fontSize
        self.labelFontSize = labelFontSize
        self.detailFontSize = detailFontSize
        self.showActivityDot = showActivityDot
        self.showDividers = showDividers
        self.maxWidth = maxWidth
        self.uiScale = uiScale
        self.backgroundTintHex = backgroundTintHex
        self.borderTintHex = borderTintHex
    }

    /// 将状态条 UI 缩放倍率安全夹紧在 0.85 ... 1.50 区间内
    public static func clampUIScale(_ scale: CGFloat) -> CGFloat {
        guard scale.isFinite else { return CGFloat(DropletDisplayPreferences.defaultStatusBarScale) }
        return min(
            max(scale, CGFloat(DropletDisplayPreferences.minStatusBarScale)),
            CGFloat(DropletDisplayPreferences.maxStatusBarScale)
        )
    }

    /// 计算指定缩放倍率下活跃圆点画布边长（与 CoreAnimation 图层容器严格对齐）
    public static func activityDotCanvasSize(uiScale: CGFloat) -> CGFloat {
        let s = clampUIScale(uiScale)
        return ceil(activityDotBaseCanvasSize * s)
    }

    /// 计算活跃圆点外圈光晕与扩散脉冲向左右两侧溢出的安全出血宽度（pt）
    public static func activityDotHaloBleed(uiScale: CGFloat) -> CGFloat {
        let s = clampUIScale(uiScale)
        let dotDiameter = activityDotBaseDiameter * s
        let canvasSize = activityDotCanvasSize(uiScale: s)
        return ceil((canvasSize - dotDiameter) * 0.5)
    }

    /// 单条内容区裁剪盒内侧应预留的左侧光晕出血边距（保持圆点绝对横坐标零偏移，同时避免光晕左缘被裁平）
    public var singleContentLeadingClipBleed: CGFloat {
        guard showActivityDot else { return 0 }
        return min(max(0, horizontalPadding), Self.activityDotHaloBleed(uiScale: uiScale))
    }

    /// 夹紧各项几何参数，避免配置越界撑破包络或文字不可读（按 uiScale 等比放大合法上下界）
    public func clamped() -> ComposerStatusBarStyleSpec {
        let s = Self.clampUIScale(uiScale)
        return ComposerStatusBarStyleSpec(
            rowHeight: min(36 * s, max(20 * s, rowHeight)),
            rowSpacing: min(8 * s, max(0, rowSpacing)),
            verticalPadding: min(10 * s, max(1 * s, verticalPadding)),
            cornerRadius: min(16 * s, max(4 * s, cornerRadius)),
            horizontalPadding: min(18 * s, max(6 * s, horizontalPadding)),
            itemSpacing: min(16 * s, max(3 * s, itemSpacing)),
            fontSize: min(14 * s, max(8.5 * s, fontSize)),
            labelFontSize: min(13 * s, max(8 * s, labelFontSize)),
            detailFontSize: min(12.5 * s, max(8 * s, detailFontSize)),
            showActivityDot: showActivityDot,
            showDividers: showDividers,
            maxWidth: min(Self.maxAllowedWidth, max(260, maxWidth)),
            uiScale: s,
            backgroundTintHex: backgroundTintHex,
            borderTintHex: borderTintHex
        )
    }

    /// 将当前样式按目标比例原生参数化缩放（保留锐利像素渲染并对齐行高半点边界）
    public func scaled(by factor: CGFloat) -> ComposerStatusBarStyleSpec {
        let base = clamped()
        let s = Self.clampUIScale(factor)
        if abs(s - 1.0) < 0.001 && abs(base.uiScale - 1.0) < 0.001 {
            return base
        }
        let ratio = s / base.uiScale
        let scaledRowHeight = ((base.rowHeight * ratio) * 2.0).rounded() / 2.0
        return ComposerStatusBarStyleSpec(
            rowHeight: scaledRowHeight,
            rowSpacing: base.rowSpacing * ratio,
            verticalPadding: base.verticalPadding * ratio,
            cornerRadius: base.cornerRadius * ratio,
            horizontalPadding: base.horizontalPadding * ratio,
            itemSpacing: base.itemSpacing * ratio,
            fontSize: base.fontSize * ratio,
            labelFontSize: base.labelFontSize * ratio,
            detailFontSize: base.detailFontSize * ratio,
            showActivityDot: base.showActivityDot,
            showDividers: base.showDividers,
            maxWidth: base.maxWidth,
            uiScale: s,
            backgroundTintHex: base.backgroundTintHex,
            borderTintHex: base.borderTintHex
        ).clamped()
    }
}

public extension ComposerStatusBarLayoutCalculator {
    /// 按有效宠物缩放倍率计算屋顶萌宠跑道逻辑高度（覆盖跨栏/拎起峰值 30pt 与角色及起跳仰角顶高 50pt，放大至 2.50x 不削头）
    static func petRoofHeight(forScale scale: Double) -> CGFloat {
        let safeScale = scale.isFinite ? scale : 1.0
        let clamped = max(1.0, min(2.50, CGFloat(safeScale)))
        return ceil(82.0 * clamped)
    }

    /// 按状态条缩放倍率计算屋顶萌宠在 NSPanel 顶部所需的额外透明出血高度
    static func petRoofExtraBleed(forScale scale: Double) -> CGFloat {
        max(petRoofExtraBleed, ceil(petRoofHeight(forScale: scale) + 2.0 - panelShadowBleed))
    }
}

public extension ComposerStatusBarDisplayModel {
    /// 返回仅对视觉样式应用缩放倍率的展示模型（供脚本模式即时响应缩放设置）
    func withScaledStyle(_ scale: CGFloat) -> ComposerStatusBarDisplayModel {
        let scaledStyle = style.scaled(by: scale)
        guard scaledStyle != style else { return self }
        return ComposerStatusBarDisplayModel(
            rows: rows,
            style: scaledStyle,
            tooltipText: tooltipText,
            activityState: activityState,
            source: source
        )
    }
}
