import AgyPulseCore
import SwiftUI

/// 动作分类胶囊徽章与明暗背景自适应配色（TimelineRowView 与水滴时间轴卡共用，消除重复色板）
enum ToolActionBadgeStyle {
    /// 从语义双主题色板按当前背景明暗精确取色
    static func resolvedColor(_ pair: AdaptiveColorPair, isDarkBackdrop: Bool) -> Color {
        pair.color(isDark: isDarkBackdrop)
    }

    /// 动作胶囊前景文字颜色（压缩态采用青碧色，切会话采用晴海蓝）
    static func foreground(
        for kind: ToolActionKind,
        isDarkBackdrop: Bool,
        isCompacting: Bool = false,
        isSessionSwitch: Bool = false
    ) -> Color {
        if isCompacting {
            return resolvedColor(SemanticTokens.compactingSpec, isDarkBackdrop: isDarkBackdrop)
        }
        if isSessionSwitch {
            return resolvedColor(SemanticTokens.accentSpec, isDarkBackdrop: isDarkBackdrop)
        }
        switch kind {
        case .cmd:
            return resolvedColor(SemanticTokens.accentSpec, isDarkBackdrop: isDarkBackdrop)
        case .edit, .write:
            return resolvedColor(SemanticTokens.warningSpec, isDarkBackdrop: isDarkBackdrop)
        case .reply:
            return resolvedColor(SemanticTokens.successSpec, isDarkBackdrop: isDarkBackdrop)
        default:
            return resolvedColor(SemanticTokens.textSecondarySpec, isDarkBackdrop: isDarkBackdrop)
        }
    }

    /// 动作胶囊填充背景色（压缩态采用青碧浅底，切会话采用晴海蓝浅底）
    static func background(
        for kind: ToolActionKind,
        isDarkBackdrop: Bool,
        isCompacting: Bool = false,
        isSessionSwitch: Bool = false
    ) -> Color {
        if isCompacting {
            return resolvedColor(SemanticTokens.compactingTintSpec, isDarkBackdrop: isDarkBackdrop)
        }
        if isSessionSwitch {
            return resolvedColor(SemanticTokens.accentTintSpec, isDarkBackdrop: isDarkBackdrop)
        }
        switch kind {
        case .cmd:
            return resolvedColor(SemanticTokens.accentTintSpec, isDarkBackdrop: isDarkBackdrop)
        case .edit, .write:
            return resolvedColor(SemanticTokens.warningTintSpec, isDarkBackdrop: isDarkBackdrop)
        case .reply:
            return resolvedColor(SemanticTokens.successTintSpec, isDarkBackdrop: isDarkBackdrop)
        default:
            return isDarkBackdrop
                ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.78)
                : Color.black.opacity(0.055)
        }
    }
}
