import AppKit
import SwiftUI

/// 单一色彩通道与透明度精确描述（用于 Figma 1:1 语义色板对齐与单元测试校验）
public struct RGBAColorSpec: Equatable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8
    public let alpha: Double

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// 大写 6 位十六进制表示（如 "#0F141F"）
    public var hexRGB: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }

    /// 转换为 sRGB 色彩空间的 AppKit NSColor
    public var nsColor: NSColor {
        NSColor(
            srgbRed: CGFloat(red) / 255.0,
            green: CGFloat(green) / 255.0,
            blue: CGFloat(blue) / 255.0,
            alpha: CGFloat(alpha)
        )
    }

    /// 转换为 SwiftUI Color
    public var color: Color {
        Color(nsColor: nsColor)
    }
}

/// 明暗双主题配对色值规范
public struct AdaptiveColorPair: Equatable, Sendable {
    public let name: String
    public let light: RGBAColorSpec
    public let dark: RGBAColorSpec

    public init(name: String, light: RGBAColorSpec, dark: RGBAColorSpec) {
        self.name = name
        self.light = light
        self.dark = dark
    }

    /// 按显式宿主明暗标志直接取对应主题 Color（避免错误继承系统色）
    public func color(isDark: Bool) -> Color {
        (isDark ? dark : light).color
    }

    /// 生成随 macOS 系统外观动态切换的 NSColor
    public func makeDynamicNSColor() -> NSColor {
        let lightSpec = light
        let darkSpec = dark
        return NSColor(name: nil) { appearance in
            let matched = appearance.bestMatch(from: [
                .darkAqua,
                .vibrantDark,
                .aqua,
                .vibrantLight,
            ])
            let isDark = (matched == .darkAqua || matched == .vibrantDark)
            return isDark ? darkSpec.nsColor : lightSpec.nsColor
        }
    }

    /// 生成随 SwiftUI / AppKit 外观自适应切换的 SwiftUI Color
    public var color: Color {
        Color(nsColor: makeDynamicNSColor())
    }
}

/// 与 Figma Semantic Collection 1:1 严格对齐的 15 组语义色板、圆角与间距设计 Token
public enum SemanticTokens {
    // MARK: - 15 组 Figma 明暗自适应色彩配对规格（供运行时渲染与单测精确核验）

    public static let bgPopoverSpec = AdaptiveColorPair(
        name: "bgPopover",
        light: RGBAColorSpec(red: 0xF7, green: 0xF8, blue: 0xFA, alpha: 1.0),
        dark: RGBAColorSpec(red: 0x14, green: 0x18, blue: 0x21, alpha: 1.0)
    )

    public static let bgCardSpec = AdaptiveColorPair(
        name: "bgCard",
        light: RGBAColorSpec(red: 0xFF, green: 0xFF, blue: 0xFF, alpha: 1.0),
        dark: RGBAColorSpec(red: 0x1C, green: 0x22, blue: 0x30, alpha: 1.0)
    )

    public static let bgSubtleSpec = AdaptiveColorPair(
        name: "bgSubtle",
        light: RGBAColorSpec(red: 0xF1, green: 0xF5, blue: 0xF9, alpha: 1.0),
        dark: RGBAColorSpec(red: 0x25, green: 0x2D, blue: 0x3E, alpha: 1.0)
    )

    public static let bgPillSpec = AdaptiveColorPair(
        name: "bgPill",
        light: RGBAColorSpec(red: 0xFF, green: 0xFF, blue: 0xFF, alpha: 1.0),
        dark: RGBAColorSpec(red: 0x1C, green: 0x22, blue: 0x30, alpha: 1.0)
    )

    public static let textPrimarySpec = AdaptiveColorPair(
        name: "textPrimary",
        light: RGBAColorSpec(red: 0x0F, green: 0x17, blue: 0x2A, alpha: 1.0),
        dark: RGBAColorSpec(red: 0xE8, green: 0xED, blue: 0xF5, alpha: 1.0)
    )

    public static let textSecondarySpec = AdaptiveColorPair(
        name: "textSecondary",
        light: RGBAColorSpec(red: 0x33, green: 0x41, blue: 0x55, alpha: 1.0),
        dark: RGBAColorSpec(red: 0xA6, green: 0xB3, blue: 0xC6, alpha: 1.0)
    )

    public static let textMutedSpec = AdaptiveColorPair(
        name: "textMuted",
        light: RGBAColorSpec(red: 0x64, green: 0x74, blue: 0x8B, alpha: 1.0),
        dark: RGBAColorSpec(red: 0x73, green: 0x81, blue: 0x96, alpha: 1.0)
    )

    public static let accentSpec = AdaptiveColorPair(
        name: "accent",
        light: RGBAColorSpec(red: 0x0B, green: 0x7A, blue: 0xF0, alpha: 1.0),
        dark: RGBAColorSpec(red: 0x4D, green: 0xA3, blue: 0xFF, alpha: 1.0)
    )

    public static let accentTintSpec = AdaptiveColorPair(
        name: "accentTint",
        light: RGBAColorSpec(red: 0x0B, green: 0x7A, blue: 0xF0, alpha: 0.12),
        dark: RGBAColorSpec(red: 0x4D, green: 0xA3, blue: 0xFF, alpha: 0.15)
    )

    public static let successSpec = AdaptiveColorPair(
        name: "success",
        light: RGBAColorSpec(red: 0x10, green: 0xB9, blue: 0x81, alpha: 1.0),
        dark: RGBAColorSpec(red: 0x30, green: 0xB8, blue: 0x7A, alpha: 1.0)
    )

    public static let successTintSpec = AdaptiveColorPair(
        name: "successTint",
        light: RGBAColorSpec(red: 0x10, green: 0xB9, blue: 0x81, alpha: 0.12),
        dark: RGBAColorSpec(red: 0x30, green: 0xB8, blue: 0x7A, alpha: 0.15)
    )

    public static let warningSpec = AdaptiveColorPair(
        name: "warning",
        light: RGBAColorSpec(red: 0xD9, green: 0x77, blue: 0x06, alpha: 1.0),
        dark: RGBAColorSpec(red: 0xD9, green: 0x9B, blue: 0x26, alpha: 1.0)
    )

    public static let warningTintSpec = AdaptiveColorPair(
        name: "warningTint",
        light: RGBAColorSpec(red: 0xD9, green: 0x77, blue: 0x06, alpha: 0.14),
        dark: RGBAColorSpec(red: 0xD9, green: 0x9B, blue: 0x26, alpha: 0.16)
    )

    public static let borderDefaultSpec = AdaptiveColorPair(
        name: "borderDefault",
        light: RGBAColorSpec(red: 0x0F, green: 0x17, blue: 0x29, alpha: 0.10),
        dark: RGBAColorSpec(red: 0xD2, green: 0xE0, blue: 0xF8, alpha: 0.14)
    )

    public static let borderDividerSpec = AdaptiveColorPair(
        name: "borderDivider",
        light: RGBAColorSpec(red: 0x0F, green: 0x17, blue: 0x29, alpha: 0.07),
        dark: RGBAColorSpec(red: 0xD2, green: 0xE0, blue: 0xF8, alpha: 0.10)
    )

    /// 全部 15 组语义色板集合
    public static let allColorSpecs: [AdaptiveColorPair] = [
        bgPopoverSpec,
        bgCardSpec,
        bgSubtleSpec,
        bgPillSpec,
        textPrimarySpec,
        textSecondarySpec,
        textMutedSpec,
        accentSpec,
        accentTintSpec,
        successSpec,
        successTintSpec,
        warningSpec,
        warningTintSpec,
        borderDefaultSpec,
        borderDividerSpec,
    ]

    // MARK: - SwiftUI 动态语义颜色入口

    public static let bgPopover = bgPopoverSpec.color
    public static let bgCard = bgCardSpec.color
    public static let bgSubtle = bgSubtleSpec.color
    public static let bgPill = bgPillSpec.color
    public static let textPrimary = textPrimarySpec.color
    public static let textSecondary = textSecondarySpec.color
    public static let textMuted = textMutedSpec.color
    public static let accent = accentSpec.color
    public static let accentTint = accentTintSpec.color
    public static let success = successSpec.color
    public static let successTint = successTintSpec.color
    public static let warning = warningSpec.color
    public static let warningTint = warningTintSpec.color
    public static let borderDefault = borderDefaultSpec.color
    public static let borderDivider = borderDividerSpec.color

    // MARK: - 独立高危告警语义色与冷灰光学基准色（不计入既有 15 组 allColorSpecs，确保兼容既有契约）

    public static let dangerSpec = AdaptiveColorPair(
        name: "danger",
        light: RGBAColorSpec(red: 0xDC, green: 0x26, blue: 0x26, alpha: 1.0),
        dark: RGBAColorSpec(red: 0xE0, green: 0x62, blue: 0x6E, alpha: 1.0)
    )

    public static let dangerTintSpec = AdaptiveColorPair(
        name: "dangerTint",
        light: RGBAColorSpec(red: 0xDC, green: 0x26, blue: 0x26, alpha: 0.12),
        dark: RGBAColorSpec(red: 0xE0, green: 0x62, blue: 0x6E, alpha: 0.16)
    )

    public static let compactingSpec = AdaptiveColorPair(
        name: "compacting",
        light: RGBAColorSpec(red: 0x08, green: 0x91, blue: 0xB2, alpha: 1.0),
        dark: RGBAColorSpec(red: 0x2D, green: 0xB8, blue: 0xC4, alpha: 1.0)
    )

    public static let compactingTintSpec = AdaptiveColorPair(
        name: "compactingTint",
        light: RGBAColorSpec(red: 0x08, green: 0x91, blue: 0xB2, alpha: 0.14),
        dark: RGBAColorSpec(red: 0x2D, green: 0xB8, blue: 0xC4, alpha: 0.18)
    )

    /// 深色冷灰白光学边框/轨道基色（#D2E0F8）
    public static let darkCoolEdgeBase = RGBAColorSpec(red: 0xD2, green: 0xE0, blue: 0xF8, alpha: 1.0)
    /// App Icon 同源品牌深海蓝水滴掺色基色（#1B4D89）
    public static let deepOceanGlassTint = RGBAColorSpec(red: 0x1B, green: 0x4D, blue: 0x89, alpha: 1.0)

    public static let danger = dangerSpec.color
    public static let dangerTint = dangerTintSpec.color
    public static let compacting = compactingSpec.color
    public static let compactingTint = compactingTintSpec.color

    // MARK: - 圆角 Token

    public static let radiusSm: CGFloat = 8
    public static let radiusMd: CGFloat = 10
    public static let radiusLg: CGFloat = 14
    public static let radiusPill: CGFloat = 999

    // MARK: - 间距 Token

    public static let space4: CGFloat = 4
    public static let space6: CGFloat = 6
    public static let space8: CGFloat = 8
    public static let space10: CGFloat = 10
    public static let space12: CGFloat = 12
    public static let space16: CGFloat = 16
}

/// 3D 透明水滴专用发丝弧双套自适应高对比色板（明暗背景反色切换，与 App Icon 同源低眩光）
public enum DropletVisualTokens {
    public static let lightNormalSpec = RGBAColorSpec(red: 0x10, green: 0xB9, blue: 0x81, alpha: 1.0)
    public static let lightElevatedSpec = RGBAColorSpec(red: 0xD9, green: 0x77, blue: 0x06, alpha: 1.0)
    public static let lightCriticalSpec = RGBAColorSpec(red: 0xDC, green: 0x26, blue: 0x26, alpha: 1.0)
    public static let lightThinkingSpec = RGBAColorSpec(red: 0x63, green: 0x66, blue: 0xF1, alpha: 1.0)
    public static let lightToolSpec = RGBAColorSpec(red: 0xF9, green: 0x73, blue: 0x16, alpha: 1.0)
    public static let lightCompactingSpec = RGBAColorSpec(red: 0x08, green: 0x91, blue: 0xB2, alpha: 1.0)

    public static let darkNormalSpec = RGBAColorSpec(red: 0x30, green: 0xB8, blue: 0x7A, alpha: 1.0)
    public static let darkElevatedSpec = RGBAColorSpec(red: 0xD9, green: 0x9B, blue: 0x26, alpha: 1.0)
    public static let darkCriticalSpec = RGBAColorSpec(red: 0xE0, green: 0x62, blue: 0x6E, alpha: 1.0)
    public static let darkThinkingSpec = RGBAColorSpec(red: 0x7E, green: 0xA6, blue: 0xFF, alpha: 1.0)
    public static let darkToolSpec = RGBAColorSpec(red: 0xE5, green: 0xA9, blue: 0x52, alpha: 1.0)
    public static let darkCompactingSpec = RGBAColorSpec(red: 0x2D, green: 0xB8, blue: 0xC4, alpha: 1.0)

    /// 精确计算给定上下文警戒等级、实时状态与背景明暗对应的外环/扩散光晕 RGB 规格（压缩态使用青碧色，其余反映上下文容量警戒）
    public static func arcColorSpec(
        severity: ContextRingSeverity,
        activityState: LiveActivityState = .idle,
        isDarkBackdrop: Bool
    ) -> RGBAColorSpec {
        if activityState == .compacting {
            return isDarkBackdrop ? darkCompactingSpec : lightCompactingSpec
        }
        switch severity {
        case .normal:
            return isDarkBackdrop ? darkNormalSpec : lightNormalSpec
        case .elevated:
            return isDarkBackdrop ? darkElevatedSpec : lightElevatedSpec
        case .critical:
            return isDarkBackdrop ? darkCriticalSpec : lightCriticalSpec
        }
    }

    /// 转换为 SwiftUI 外环/扩散光晕颜色（绿 <70% · 黄 70–84% · 红 >=85%）
    public static func arcColor(
        severity: ContextRingSeverity,
        activityState: LiveActivityState = .idle,
        isDarkBackdrop: Bool
    ) -> Color {
        Color(
            nsColor: arcColorSpec(
                severity: severity,
                activityState: activityState,
                isDarkBackdrop: isDarkBackdrop
            ).nsColor
        )
    }
}
