import Foundation

/// 输入框顶部状态条屋顶萌宠伴侣（共 4 猫 + 4 狗 + 2 僵尸 + 1 篮球鸡 = 11 只官方萌宠）
public enum ComposerStatusBarPetCompanion: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 关闭萌宠伴侣（仅保留纯净状态条）
    case off
    /// 橘猫（虎斑纹 + 奶白胸腹 + 晴海蓝小项圈）
    case orangeCat
    /// 布偶猫（珍珠白绒毛 + 重点色耳尾 + 冰蓝玻璃珠眼）
    case ragdollCat
    /// 黑猫（曜石柔光黑 + 琥珀金瞳）
    case blackCat
    /// 三花猫（雪白毛底 + 暖橘与焦糖深棕斑块）
    case calicoCat
    /// 柯基（短腿小跑 + 白桃翘臀 + 翡翠绿项圈）
    case corgi
    /// 柴犬（豆豆眉 + 蓬松卷尾 + 吐舌疾奔）
    case shiba
    /// 哈士奇（冷银灰面罩 + 冰蓝眼 + 蓬松狼尾）
    case husky
    /// 金毛（奶油金毛 + 温柔垂耳 + 温暖深棕眼）
    case goldenRetriever
    /// 西方丧尸（薄荷灰绿呆萌脸 + 创可贴 + 破洞夹克 + 蹒跚小碎步）
    case westernZombie
    /// 中国僵尸（清代小官帽 + 亮黄朱砂符 + 祥云官服 + 双脚并拢蹦跳）
    case chineseZombie
    /// 中分篮球鸡（银灰蓬松中分头 + 黑色背带裤 + 独立物理小篮球）
    case basketballChick

    /// 默认开启哈士奇，让未自定义过萌宠伴侣的用户即可在状态条顶部见到屋顶陪伴
    public static let defaultStyle: Self = .husky

    public var id: String { rawValue }

    /// 是否启用了屋顶萌宠
    public var isEnabled: Bool { self != .off }

    /// 供图鉴网格展示的所有萌宠品种（11 只官方萌宠，不含关闭项）
    public static let enabledCases: [Self] = allCases.filter(\.isEnabled)

    /// 是否为犬类（影响吐舌奔跑、垂耳/卷尾与嗅探摇尾细节）
    public var isDog: Bool {
        self == .corgi || self == .shiba || self == .husky || self == .goldenRetriever
    }

    /// 是否为双足僵尸角色
    public var isBipedalZombie: Bool {
        self == .westernZombie || self == .chineseZombie
    }

    /// 是否为中分篮球鸡（支持独立小篮球物理与指尖转球）
    public var isBasketballChick: Bool {
        self == .basketballChick
    }

    /// 默认绑定的物理步态模式
    public var defaultGaitProfile: ComposerStatusBarPetGaitProfile {
        if self == .westernZombie { return .zombieShuffle }
        if self == .chineseZombie { return .jiangshiHop }
        if self == .basketballChick { return .dribbleBounce }
        return .quadruped
    }

    /// 对应的系统原生 Apple Color Emoji 字符
    public var nativeEmojiGlyph: String {
        if self == .basketballChick { return "🐔" }
        switch self {
        case .off, .orangeCat, .ragdollCat, .calicoCat:
            return "🐈"
        case .blackCat:
            return "🐈‍⬛"
        case .corgi, .shiba, .husky:
            return "🐕"
        case .goldenRetriever:
            return "🦮"
        case .westernZombie:
            return "🧟"
        case .chineseZombie:
            return "🧛"
        case .basketballChick:
            return "🐔"
        }
    }

    /// 默认投喂零食名称
    public var defaultTreatLabel: String {
        if self == .westernZombie { return L10n.tr("小脑子", en: "Mini Brain") }
        if self == .chineseZombie { return L10n.tr("糯米团子", en: "Rice Ball") }
        if self == .basketballChick { return L10n.tr("玉米粒", en: "Corn Kernel") }
        return isDog ? L10n.tr("小骨头", en: "Bone Treat") : L10n.tr("小鱼干", en: "Fish Treat")
    }

    /// 默认投喂零食 Emoji（猫狗继续沿用精致矢量鱼干/骨头为 nil）
    public var defaultTreatEmoji: String? {
        if self == .westernZombie { return "🧠" }
        if self == .chineseZombie { return "🍡" }
        if self == .basketballChick { return "🌽" }
        return nil
    }

    /// 图鉴卡片下方简短名称
    public var shortTitle: String {
        Self.metadataMap[self]?.shortTitle ?? L10n.tr("无宠物", en: "None")
    }

    /// 右键菜单及详情显示名称
    public var displayTitle: String {
        Self.metadataMap[self]?.displayTitle ?? L10n.tr("关闭", en: "Off")
    }

    /// 设置页副标题描述
    public var subtitle: String {
        Self.metadataMap[self]?.subtitle ?? ""
    }

    private struct Metadata {
        let shortTitle: String
        let displayTitle: String
        let subtitle: String
    }

    private static var metadataMap: [Self: Metadata] {
        [
            .off: Metadata(
                shortTitle: L10n.tr("无宠物", en: "None"),
                displayTitle: L10n.tr("关闭", en: "Off"),
                subtitle: L10n.tr("仅保留状态条本体与光学流光，无屋顶萌宠", en: "Status bar and optical glow only, no rooftop pet")
            ),
            .orangeCat: Metadata(
                shortTitle: L10n.tr("橘猫", en: "Tabby"),
                displayTitle: L10n.tr("橘猫", en: "Orange Tabby"),
                subtitle: L10n.tr("虎斑暖橘猫在状态条顶缘伴跑、打盹与跨栏跳", en: "Tabby cat running, napping, and vaulting along the bar roof")
            ),
            .ragdollCat: Metadata(
                shortTitle: L10n.tr("布偶猫", en: "Ragdoll"),
                displayTitle: L10n.tr("布偶猫", en: "Ragdoll Cat"),
                subtitle: L10n.tr("冰蓝眼珍珠白布偶猫，优雅巡逻与同步流光", en: "Blue-eyed ragdoll cat patrolling in sync with the status beam")
            ),
            .blackCat: Metadata(
                shortTitle: L10n.tr("黑猫", en: "Black Cat"),
                displayTitle: L10n.tr("黑猫", en: "Black Cat"),
                subtitle: L10n.tr("曜石黑猫配琥珀金瞳，在浅/深宿主背景都醒目灵动", en: "Obsidian black cat with amber eyes and high backdrop contrast")
            ),
            .calicoCat: Metadata(
                shortTitle: L10n.tr("三花猫", en: "Calico"),
                displayTitle: L10n.tr("三花猫", en: "Calico Cat"),
                subtitle: L10n.tr("雪白毛底叠暖橘与深棕斑块，灵巧伴跑不遮字", en: "Tricolor calico cat sprinting lightly above the status bar")
            ),
            .corgi: Metadata(
                shortTitle: L10n.tr("柯基", en: "Corgi"),
                displayTitle: L10n.tr("柯基", en: "Corgi"),
                subtitle: L10n.tr("短腿白桃臀小柯基随输出速率欢快飞奔", en: "Short-legged corgi sprinting along at live token speed")
            ),
            .shiba: Metadata(
                shortTitle: L10n.tr("柴犬", en: "Shiba"),
                displayTitle: L10n.tr("柴犬", en: "Shiba Inu"),
                subtitle: L10n.tr("豆豆眉卷尾柴犬陪你写代码，遇回底球自动跳跃", en: "Curly-tailed shiba companion with split-gap hurdle jumps")
            ),
            .husky: Metadata(
                shortTitle: L10n.tr("哈士奇", en: "Husky"),
                displayTitle: L10n.tr("哈士奇", en: "Husky"),
                subtitle: L10n.tr("冷银灰面罩加冰蓝瞳孔，活力奔跑跨越状态条裂口", en: "Silver-coated husky with icy blue eyes vaulting bar gaps")
            ),
            .goldenRetriever: Metadata(
                shortTitle: L10n.tr("金毛", en: "Golden"),
                displayTitle: L10n.tr("金毛", en: "Golden Retriever"),
                subtitle: L10n.tr("奶油金毛配温柔垂耳，陪伴思考、工具拍击与长待机打盹", en: "Warm golden retriever with floppy ears and gentle idle naps")
            ),
            .westernZombie: Metadata(
                shortTitle: L10n.tr("西方丧尸", en: "Zombie"),
                displayTitle: L10n.tr("西方丧尸", en: "Western Zombie"),
                subtitle: L10n.tr("薄荷灰绿呆萌小丧尸，蹒跚拖步、呆毛创可贴、喂小脑子与躺平装死", en: "Minty cute zombie shuffling, brain treats, and play-dead naps")
            ),
            .chineseZombie: Metadata(
                shortTitle: L10n.tr("中国僵尸", en: "Jiangshi"),
                displayTitle: L10n.tr("中国僵尸", en: "Chinese Jiangshi"),
                subtitle: L10n.tr(
                    "清代红珠小官帽配飘动黄符，双脚蹦跳、点击定身 1.5s 与再点揭符",
                    en: "Cute jiangshi hopping with fluttering talisman, click to seal & unseal"
                )
            ),
            .basketballChick: Metadata(
                shortTitle: L10n.tr("篮球鸡", en: "Hoop Chick"),
                displayTitle: L10n.tr("中分篮球鸡", en: "Hoop Chick"),
                subtitle: L10n.tr("篮球练习鸡 · 运球转球", en: "Practice hoop chick · dribbling & ball spinning")
            )
        ]
    }
}

/// 屋顶萌宠渲染画风（4 套完整画风全部内建支持，共用物理引擎）
public enum ComposerStatusBarPetRenderStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 默认：3D 精致 Emoji 立体体积渐变
    case emoji3d
    /// 系统原生 Apple Color Emoji 弹跳拟态
    case nativeEmoji
    /// 暖萌粗描边矢量卡通骨骼
    case cartoon
    /// 24×16 锐利微像素复古电子宠
    case pixel

    public static let defaultStyle: Self = .emoji3d

    public var id: String { rawValue }

    /// 卡片下方简短名称
    public var shortTitle: String {
        switch self {
        case .emoji3d:
            return L10n.tr("3D Emoji", en: "3D Emoji")
        case .nativeEmoji:
            return L10n.tr("原生 Emoji", en: "Native Emoji")
        case .cartoon:
            return L10n.tr("描边卡通", en: "Cartoon")
        case .pixel:
            return L10n.tr("微像素", en: "Pixel")
        }
    }

    /// 右键菜单显示名称
    public var displayTitle: String {
        switch self {
        case .emoji3d:
            return L10n.tr("3D 精致 Emoji（默认）", en: "3D Emoji (Default)")
        case .nativeEmoji:
            return L10n.tr("原生 Apple Emoji", en: "Native Apple Emoji")
        case .cartoon:
            return L10n.tr("暖萌描边卡通", en: "Outlined Cartoon")
        case .pixel:
            return L10n.tr("微像素 24×16", en: "Micro Pixel 24×16")
        }
    }

    /// 特征说明
    public var subtitle: String {
        switch self {
        case .emoji3d:
            return L10n.tr("无粗黑描边，立体软绒渐变与玻璃珠双高光眼", en: "Smooth 3D volume shading and glossy eyes without heavy outlines")
        case .nativeEmoji:
            return L10n.tr("系统原生彩色 Emoji 符号驱动物理弹跳", en: "macOS native color emoji driven by the live physics engine")
        case .cartoon:
            return L10n.tr("圆润暖棕描边插画风，线条明快可爱", en: "Playful rounded outline illustration style")
        case .pixel:
            return L10n.tr("24×16 整数点阵零模糊渲染，复古电子宠手感", en: "Crisp 24×16 pixel-art sprite matrices for retro vibes")
        }
    }
}
