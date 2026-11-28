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
        maxWidth: 780,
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
        maxWidth: CGFloat = 780,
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
        self.backgroundTintHex = backgroundTintHex
        self.borderTintHex = borderTintHex
    }

    /// 夹紧各项几何参数，避免配置越界撑破包络或文字不可读
    public func clamped() -> ComposerStatusBarStyleSpec {
        ComposerStatusBarStyleSpec(
            rowHeight: min(36, max(20, rowHeight)),
            rowSpacing: min(8, max(0, rowSpacing)),
            verticalPadding: min(10, max(1, verticalPadding)),
            cornerRadius: min(16, max(4, cornerRadius)),
            horizontalPadding: min(18, max(6, horizontalPadding)),
            itemSpacing: min(16, max(3, itemSpacing)),
            fontSize: min(14, max(8.5, fontSize)),
            labelFontSize: min(13, max(8, labelFontSize)),
            detailFontSize: min(12.5, max(8, detailFontSize)),
            showActivityDot: showActivityDot,
            showDividers: showDividers,
            maxWidth: min(1100, max(260, maxWidth)),
            backgroundTintHex: backgroundTintHex,
            borderTintHex: borderTintHex
        )
    }
}
