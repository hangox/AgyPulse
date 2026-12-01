import Foundation

/// 屋顶萌宠步态物理模式（支持四足标准步态、西方丧尸蹒跚拖步、中国僵尸双脚并拢跳与篮球鸡双足运球）
public enum ComposerStatusBarPetGaitProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 标准四足步态（猫狗默认）
    case quadruped
    /// 西方丧尸：一瘸一拐不对称蹒跚拖行 + 装死躺平
    case zombieShuffle
    /// 中国僵尸：双脚并拢有节奏弹跳 + 镇尸黄符惯性摆动 + 立正定身
    case jiangshiHop
    /// 中分篮球鸡：双足运球拍球弹跳 + 单指转球 + 抱球拉杆飞跃
    case dribbleBounce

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
        }
    }

    /// 宽松解码：兼容旧配置与未知步态值，安全回退 .quadruped
    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "quadruped"
        self = ComposerStatusBarPetGaitProfile(rawValue: raw) ?? .quadruped
    }
}
