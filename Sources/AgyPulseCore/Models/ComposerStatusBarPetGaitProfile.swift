import Foundation

/// 屋顶萌宠步态物理模式（支持四足标准步态、西方丧尸蹒跚、中国僵尸蹦跳、篮球鸡运球与圣诞雪橇滑行）
public enum ComposerStatusBarPetGaitProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 标准四足步态（猫狗默认）
    case quadruped
    /// 西方丧尸：一瘸一拐不对称蹒跚拖行 + 装死躺平
    case zombieShuffle
    /// 中国僵尸：双脚并拢有节奏弹跳 + 镇尸黄符惯性摆动 + 立正定身
    case jiangshiHop
    /// 中分篮球鸡：双足运球拍球弹跳 + 单指转球 + 抱球拉杆飞跃
    case dribbleBounce
    /// 圣诞双雪橇：贴屋顶平稳滑行 + 高速离地低空飞行 + 灯笼摆动 + 抬头跨栏
    case sleighGlide

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .quadruped:
            return L10n.tr("四足小跑", en: "Quadruped")
        case .zombieShuffle:
            return L10n.tr("丧尸蹒跚", en: "Zombie Shuffle")
        case .jiangshiHop:
            return L10n.tr("僵尸蹦跳", en: "Jiangshi Hop")
        case .dribbleBounce:
            return L10n.tr("双足运球", en: "Dribble Hop")
        case .sleighGlide:
            return L10n.tr("雪橇滑行", en: "Sleigh Glide")
        }
    }

    public var subtitle: String {
        switch self {
        case .quadruped:
            return L10n.tr("四足标准慢走、疾奔与抛物线跨栏跳", en: "Standard four-legged walk, run, and hurdle jump")
        case .zombieShuffle:
            return L10n.tr("一瘸一拐蹒跚晃动、双手拍击玻璃与躺平装死", en: "Asymmetric zombie shuffle, glass tapping, and play-dead nap")
        case .jiangshiHop:
            return L10n.tr("双脚并拢节律弹跳、黄符随惯性飘动与立正定身", en: "Two-foot rhythmic hopping, fluttering talisman, and freeze stance")
        case .dribbleBounce:
            return L10n.tr("双足慢走快攻运球、指尖转球与腾空拉杆上篮", en: "Two-foot dribbling stride, finger ball-spin, and layup leaps")
        case .sleighGlide:
            return L10n.tr("贴屋顶平稳滑行、高速离地低飞、灯笼惯性摆动与跨栏抬头飞跃", en: "Smooth roof glide, high-TPS flight, swaying lantern, and hurdle pitch")
        }
    }

    /// 宽松解码：兼容旧配置与未知步态值，安全回退 .quadruped
    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "quadruped"
        self = ComposerStatusBarPetGaitProfile(rawValue: raw) ?? .quadruped
    }
}
