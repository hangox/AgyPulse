import Foundation

/// 窗口右上角萌宠性格模式（纯数据驱动，控制摸头/完成/警觉/睡眠时的专属微表情与动作性格）
public enum CornerPetPersonality: String, Codable, Equatable, Sendable {
    /// 欢快元气性格（默认：既有猫狗通用的 `^ ^` 微笑弯月眼与积极探头贴蹭）
    case cheerful
    /// 厌世死鱼眼性格（红鱼打工人：摸头嫌弃半眯翻白眼+沉头晃须，完成佛系一字眼慢点头）
    case deadpan
    /// 呆滞受惊性格（棕鱼打工人：摸头老板拍肩式瞳孔地震+惊慌抬鳍微颤，睡眠平直放空闭眼）
    case stunned
    /// 呆萌吮指性格（呆呆鱼：常态放空吮指、思考歪头嘬手、编码单爪盲打、摸头社恐缩头半眯贪恋嘬手、警觉石化瞳孔骤缩炸背鳍、睡眠含指歪头打盹）
    case dopey
}

/// 顶层羽化物理眼睑的闭合几何样式
public enum CornerPetEyelidStyle: String, Codable, Equatable, Sendable {
    /// 常规自然眨眼或弧形闭眼
    case naturalBlink
    /// 欢快 `^ ^` 微笑弯月眼
    case happyArc
    /// 水平平直厚眼皮半压 / 一字闭眼 `— —`
    case flatDeadpan
}
