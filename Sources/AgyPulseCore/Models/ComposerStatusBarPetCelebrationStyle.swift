import Foundation

/// 任务完成庆祝动作风格（从活跃态转回空闲态且满足防误触门槛时触发）
public enum ComposerStatusBarPetCelebrationStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 默认：按任务活跃时长/是否经历压缩自动分轻/重两档（轻任务小蹦亮星，重任务 360° 胜利空翻撒花 + 猫狗致礼）
    case tieredCeremony
    /// 安静优雅小鞠躬 + 柔和闪星，零跳跃零干扰
    case gentleBow
    /// 安全玻璃翼内往返小跑撒欢 + 原地蹦高撒星
    case joyfulSprint
    /// 关闭完成庆祝动作
    case off

    public static let defaultStyle: Self = .tieredCeremony

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .tieredCeremony:
            return L10n.tr("分档仪式感", en: "Tiered")
        case .gentleBow:
            return L10n.tr("极简鞠躬", en: "Bow")
        case .joyfulSprint:
            return L10n.tr("元气撒欢", en: "Sprint")
        case .off:
            return L10n.tr("关闭", en: "Off")
        }
    }

    public var displayTitle: String { shortTitle }

    public var subtitle: String {
        switch self {
        case .tieredCeremony:
            return L10n.tr(
                "轻任务小蹦亮星；长任务或压缩后 360° 胜利空翻撒花并致礼",
                en: "Hop & sparkle for quick tasks; victory flip & confetti after heavy runs"
            )
        case .gentleBow:
            return L10n.tr(
                "任务收尾时原地优雅鞠躬并飘起闪星与气泡，克制无干扰",
                en: "Subtle bow and soft starlight upon completion without jumping"
            )
        case .joyfulSprint:
            return L10n.tr(
                "在安全玻璃翼内欢快折返小跑并原地蹦高庆祝",
                en: "Playful dash within the active bar wing followed by a victory hop"
            )
        case .off:
            return L10n.tr(
                "仅保留基础待机与睡眠转换，不播放任务完成庆祝动画",
                en: "Skip task-completion celebrations and transition directly to idle"
            )
        }
    }
}
