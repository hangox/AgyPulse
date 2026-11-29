import AgyPulseCore
import SwiftUI

/// 综合编排阶段与多模型步骤的统一视觉语义配色收口（遵循域 A 明暗宿主反色规范，供顶栏/Hero/趋势图/时间轴共用）
enum StepModelBadgeStyle {
    /// 阶段前缀短字（规划 -> `规`/`P`，执行 -> `执`/`E`，普通多模型为 nil）
    static func phasePrefix(for phase: OrchestratorPhase?) -> String? {
        switch phase {
        case .planning:
            return L10n.tr("规", en: "P")
        case .executing:
            return L10n.tr("执", en: "E")
        case nil:
            return nil
        }
    }

    /// 模型角色主前景色（规划用晴海蓝，执行用青碧色，普通多模型用次级冷灰）
    static func foreground(for phase: OrchestratorPhase?, isDarkBackdrop: Bool) -> Color {
        switch phase {
        case .planning:
            return SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        case .executing:
            return SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop)
        case nil:
            return SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        }
    }

    /// 模型角色胶囊浅底色（规划用晴海蓝浅底，执行用青碧浅底，普通多模型用轻雾灰底）
    static func background(for phase: OrchestratorPhase?, isDarkBackdrop: Bool) -> Color {
        switch phase {
        case .planning:
            return SemanticTokens.accentTintSpec.color(isDark: isDarkBackdrop)
        case .executing:
            return SemanticTokens.compactingTintSpec.color(isDark: isDarkBackdrop)
        case nil:
            return isDarkBackdrop
                ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.78)
                : Color.black.opacity(0.055)
        }
    }

    /// 速率趋势柱主体颜色（编排执行步用青碧色，规划步与普通步用晴海蓝）
    static func trendBarColor(for phase: OrchestratorPhase?, isDarkBackdrop: Bool) -> Color {
        switch phase {
        case .executing:
            return SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop)
        case .planning, nil:
            return SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        }
    }

    /// 切换分割条缓存微胶囊前景色（复用全产品健康绿 / 预警琥珀 / 高危珊瑚红语义色）
    static func cacheForeground(for tone: CacheHitTone, isDarkBackdrop: Bool) -> Color {
        switch tone {
        case .healthy:
            return SemanticTokens.successSpec.color(isDark: isDarkBackdrop)
        case .warning:
            return SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
        case .critical:
            return SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
        case .neutral:
            return SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        }
    }

    /// 切换分割条缓存微胶囊浅底色（遵循域 A 明暗宿主反色规范）
    static func cacheBackground(for tone: CacheHitTone, isDarkBackdrop: Bool) -> Color {
        switch tone {
        case .healthy:
            return SemanticTokens.successTintSpec.color(isDark: isDarkBackdrop)
        case .warning:
            return SemanticTokens.warningTintSpec.color(isDark: isDarkBackdrop)
        case .critical:
            return SemanticTokens.dangerTintSpec.color(isDark: isDarkBackdrop)
        case .neutral:
            return isDarkBackdrop
                ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.78)
                : Color.black.opacity(0.055)
        }
    }
}
