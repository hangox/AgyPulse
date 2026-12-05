import Foundation

/// 中国鳌拜拉雪橇牵引模式（默认瑞兽拉车，支持一键热切为第一勇士亲自套绳拉车）
public enum AobaiSleighPullMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 方案 A：红围巾 Q 版小白瑞狮在前拉朱红金檐雪橇，鳌拜威风坐车上
    case beast
    /// 方案 B：满洲第一勇士鳌拜本人套红绸粗绳，亲自拉满车金元宝礼盒狂奔
    case warrior

    public static let defaultMode: Self = .beast

    public var id: String { rawValue }

    /// 宽松解码：兼容旧配置与未知值，安全回退 .beast
    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? Self.defaultMode.rawValue
        self = Self(rawValue: raw) ?? Self.defaultMode
    }

    /// 分段控件与菜单短标题
    public var shortTitle: String {
        switch self {
        case .beast:
            return L10n.tr("瑞兽拉车", en: "Beast Pull")
        case .warrior:
            return L10n.tr("勇士亲拉", en: "Warrior Pull")
        }
    }

    /// 详细展示名称
    public var displayTitle: String {
        switch self {
        case .beast:
            return L10n.tr("瑞兽拉车（红围巾小瑞狮）", en: "Beast Pull (Lucky Lion)")
        case .warrior:
            return L10n.tr("勇士亲拉（鳌拜亲自套绳）", en: "Warrior Pull (Aobai Himself)")
        }
    }

    /// 设置页副标题描述
    public var subtitle: String {
        switch self {
        case .beast:
            return L10n.tr(
                "红围巾 Q 版小瑞狮在前拉朱红金檐雪橇，车尾摇摆红灯笼，鳌拜威风坐车上",
                en: "Scarf-wearing lucky lion pulls the gilded crimson sleigh while Aobai rides"
            )
        case .warrior:
            return L10n.tr(
                "满洲第一勇士鳌拜本人套红绸粗绳，大步流星亲自拉满车金元宝红礼盒狂奔",
                en: "Aobai himself straps on the crimson silk rope and pulls the treasure-loaded sleigh"
            )
        }
    }
}

/// 输入框顶部状态条屋顶萌宠伴侣（共 4 猫 + 4 狗 + 2 僵尸 + 1 篮球鸡 + 2 圣诞双雪橇 = 13 只官方萌宠）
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
    /// 西方圣诞老人拉雪橇（红鼻子鲁道夫前导 + 烫金冰刀雪橇 + 礼盒拐杖糖）
    case westernSantaSleigh
    /// 中国鳌拜拉雪橇（红顶戴暖帽 + 炸裂大白胡 + 深红织金白貂毛大氅 + 摆动红灯笼雪橇）
    case aobaiSleigh

    /// 默认开启哈士奇，让未自定义过萌宠伴侣的用户即可在状态条顶部见到屋顶陪伴
    public static let defaultStyle: Self = .husky

    public var id: String { rawValue }

    /// 是否启用了屋顶萌宠
    public var isEnabled: Bool { self != .off }

    /// 供图鉴网格展示的所有萌宠品种（13 只官方萌宠，不含关闭项）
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

    /// 是否为圣诞双雪橇编队（启用 118×68 宽画布与 .sleighGlide 物理步态）
    public var isSleigh: Bool {
        self == .westernSantaSleigh || self == .aobaiSleigh
    }

    /// 默认绑定的物理步态模式
    public var defaultGaitProfile: ComposerStatusBarPetGaitProfile {
        if self == .westernZombie { return .zombieShuffle }
        if self == .chineseZombie { return .jiangshiHop }
        if self == .basketballChick { return .dribbleBounce }
        if isSleigh { return .sleighGlide }
        return .quadruped
    }

    /// 对应的系统原生 Apple Color Emoji 字符
    public var nativeEmojiGlyph: String {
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
        case .westernSantaSleigh:
            return "🎅"
        case .aobaiSleigh:
            return "🏮"
        }
    }

    /// 默认投喂零食名称
    public var defaultTreatLabel: String {
        if self == .westernZombie { return L10n.tr("小脑子", en: "Mini Brain") }
        if self == .chineseZombie { return L10n.tr("糯米团子", en: "Rice Ball") }
        if self == .basketballChick { return L10n.tr("玉米粒", en: "Corn Kernel") }
        if self == .westernSantaSleigh { return L10n.tr("姜饼人", en: "Gingerbread") }
        if self == .aobaiSleigh { return L10n.tr("冰糖葫芦", en: "Tanghulu") }
        return isDog ? L10n.tr("小骨头", en: "Bone Treat") : L10n.tr("小鱼干", en: "Fish Treat")
    }

    /// 默认投喂零食 Emoji（猫狗继续沿用精致矢量鱼干/骨头为 nil）
    public var defaultTreatEmoji: String? {
        if self == .westernZombie { return "🧠" }
        if self == .chineseZombie { return "🍡" }
        if self == .basketballChick { return "🌽" }
        if self == .westernSantaSleigh { return "🍪" }
        if self == .aobaiSleigh { return "🍡" }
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
            ),
            .westernSantaSleigh: Metadata(
                shortTitle: L10n.tr("圣诞老人", en: "Santa Sleigh"),
                displayTitle: L10n.tr("圣诞老人拉雪橇", en: "Santa's Sleigh"),
                subtitle: L10n.tr(
                    "红鼻鲁道夫前导烫金冰刀雪橇，高速离地低空飞行、摇铜铃与满载礼盒拐杖糖",
                    en: "Rudolph-led gilded sleigh with low-altitude flight, jingling bell & holiday gifts"
                )
            ),
            .aobaiSleigh: Metadata(
                shortTitle: L10n.tr("鳌拜雪橇", en: "Aobai Sleigh"),
                displayTitle: L10n.tr("鳌拜拉雪橇", en: "Aobai's Sleigh"),
                subtitle: L10n.tr(
                    "红顶戴大白胡配朱红金檐红灯笼雪橇，支持瑞兽拉车 / 勇士亲拉一键热切",
                    en: "Crimson-capped Aobai with swaying lantern sleigh; instant beast/warrior pull switch"
                )
            )
        ]
    }
}

/// 屋顶萌宠渲染画风（已统一收敛为唯一 3D 精致立体画风）
public enum ComposerStatusBarPetRenderStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 唯一默认：3D 精致立体体积渐变
    case emoji3d

    public static let defaultStyle: Self = .emoji3d

    public var id: String { rawValue }

    /// 向后兼容解码：历史配置的 pixel / cartoon / nativeEmoji 等值一律无痛迁移为 .emoji3d
    public init(from decoder: Decoder) throws {
        _ = try? decoder.singleValueContainer().decode(String.self)
        self = .emoji3d
    }

    /// 卡片下方简短名称
    public var shortTitle: String {
        L10n.tr("3D 精致", en: "3D Style")
    }

    /// 右键菜单显示名称
    public var displayTitle: String {
        L10n.tr("3D 精致", en: "3D Style")
    }

    /// 特征说明
    public var subtitle: String {
        L10n.tr("无粗黑描边，立体软绒渐变与玻璃珠双高光眼", en: "Smooth 3D volume shading and glossy eyes without heavy outlines")
    }
}
