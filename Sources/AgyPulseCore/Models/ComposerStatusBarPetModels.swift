import Foundation

/// 屋顶 3D Emoji 萌宠当前肢体姿态
public enum ComposerStatusBarPetPose: String, Equatable, Sendable {
    case sit
    case stretch
    case sleep
    case walk
    case run
    case paw
    case compact
    case jump
    case dragged
    case falling
    case backflip
    case eating
    case celebrate
    case frozen
    case shooting

    /// 是否属于鼠标交互专属强接管姿态（60fps 驱动，优先于自动活动状态机）
    public var isInteractivePose: Bool {
        switch self {
        case .dragged, .falling, .backflip, .eating, .celebrate, .frozen, .shooting:
            return true
        case .sit, .stretch, .sleep, .walk, .run, .paw, .compact, .jump:
            return false
        }
    }
}

/// 任务完成庆祝动作档位（轻任务小蹦亮星 / 长任务或压缩后高能胜利空翻撒花）
public enum ComposerStatusBarPetCelebrationTier: String, Equatable, Sendable {
    case light
    case heavy
}

/// 庆祝与节日尾迹抛洒粒子种类（闪星 / 彩屑 / 爱心 / 雪花 / 圣诞彩盒 / 拐杖糖 / 金元宝 / 小红包 / 星尘微粒）
public enum PetCelebrationParticleKind: Equatable, Sendable {
    case star
    case confetti
    case heart
    case snowflake
    case giftBox
    case candyCane
    case goldIngot
    case redPacket
    case sparkDot
}

/// 任务完成庆祝抛洒粒子
public struct ComposerStatusBarPetCelebrationParticle: Equatable, Sendable {
    public var kind: PetCelebrationParticleKind
    public var x: Double
    public var y: Double
    public var vx: Double
    public var vy: Double
    public var colorHex: UInt32
    public var size: Double
    public var life: Double
    public var maxLife: Double

    public init(
        kind: PetCelebrationParticleKind,
        x: Double,
        y: Double,
        vx: Double,
        vy: Double,
        colorHex: UInt32,
        size: Double = 3.2,
        life: Double,
        maxLife: Double
    ) {
        self.kind = kind
        self.x = x
        self.y = y
        self.vx = vx
        self.vy = vy
        self.colorHex = colorHex
        self.size = size
        self.life = life
        self.maxLife = maxLife
    }
}

/// 宠物头顶飘浮情绪符号种类
public enum ComposerStatusBarPetFloaterKind: Equatable, Sendable {
    case zzz
    case heart
    case bang
    case dots
    case sweat
    case note
    case sparkle
}

/// 宠物专属投喂小零食种类（猫给小鱼干、狗给小骨头）
public enum ComposerStatusBarPetTreatKind: String, Equatable, Sendable {
    case fish
    case bone
}

/// 屋顶在途或啃食中的小零食实体（支持自定义宠物零食 Emoji）
public struct ComposerStatusBarPetTreat: Equatable, Sendable {
    public var kind: ComposerStatusBarPetTreatKind
    public var x: Double
    public var y: Double
    public var vy: Double
    public var landed: Bool
    public var eatProgress: Double
    public var customEmoji: String?
    public var customLabel: String?

    public init(
        kind: ComposerStatusBarPetTreatKind,
        x: Double,
        y: Double,
        vy: Double = 0,
        landed: Bool = false,
        eatProgress: Double = 0,
        customEmoji: String? = nil,
        customLabel: String? = nil
    ) {
        self.kind = kind
        self.x = x
        self.y = y
        self.vy = vy
        self.landed = landed
        self.eatProgress = eatProgress
        self.customEmoji = customEmoji
        self.customLabel = customLabel
    }
}

/// 宠物头顶极简状态联动短气泡（自动消散，不抢焦点、不遮挡正文）
public struct ComposerStatusBarPetSpeechBubble: Equatable, Sendable {
    public var text: String
    public var life: Double
    public var maxLife: Double

    public init(text: String, life: Double = 1.9, maxLife: Double = 1.9) {
        self.text = text
        self.life = life
        self.maxLife = maxLife
    }
}

/// 外部交互菜单、双击或预览测试派发给物理引擎的指令
public enum ComposerStatusBarPetCommand: Equatable, Sendable {
    case petHead
    case feedTreat
    case napNow
    case ringBellWake
    case spinBasketball
    case shootBasketball
    case previewCelebration(ComposerStatusBarPetCelebrationTier)
    case starThanksCelebration(bubbleText: String)
}

/// 单击摸头时的会话上下文快照（用于生成状态联动短气泡）
public struct ComposerStatusBarPetTapContext: Equatable, Sendable {
    public let companion: ComposerStatusBarPetCompanion
    public let activityState: LiveActivityState
    public let streamTps: Double
    public let isCriticalContext: Bool
    public let customPet: CustomPetDefinition?
    public let aobaiPullMode: AobaiSleighPullMode

    public init(
        companion: ComposerStatusBarPetCompanion,
        activityState: LiveActivityState,
        streamTps: Double = 0,
        isCriticalContext: Bool = false,
        customPet: CustomPetDefinition? = nil,
        aobaiPullMode: AobaiSleighPullMode = .defaultMode
    ) {
        self.companion = companion
        self.activityState = activityState
        self.streamTps = streamTps
        self.isCriticalContext = isCriticalContext
        self.customPet = customPet
        self.aobaiPullMode = aobaiPullMode
    }
}

/// 一次成功鼠标/菜单互动产生的可统计事件
public enum ComposerStatusBarPetInteractionEvent: Equatable, Sendable {
    case petHead
    case comboCheer
    case strokePet
    case feedTreat
    case dropLanding

    /// 是否计入今日温柔陪伴次数（摸头 / 连击 / 撸毛 / 喂食均计入）
    public var recordsDailyInteraction: Bool {
        self != .dropLanding
    }

    public var isTreatEvent: Bool {
        self == .feedTreat
    }
}

/// 宠物头顶飘浮情绪符号状态
public struct ComposerStatusBarPetFloater: Equatable, Sendable {
    public var kind: ComposerStatusBarPetFloaterKind
    public var x: Double
    public var y: Double
    public var vx: Double
    public var vy: Double
    public var life: Double
    public var maxLife: Double

    public init(
        kind: ComposerStatusBarPetFloaterKind, x: Double, y: Double,
        vx: Double, vy: Double, life: Double, maxLife: Double
    ) {
        self.kind = kind; self.x = x; self.y = y
        self.vx = vx; self.vy = vy; self.life = life; self.maxLife = maxLife
    }
}

/// 奔跑脚印残影
public struct ComposerStatusBarPetFootprint: Equatable, Sendable {
    public var x: Double
    public var life: Double
    public var maxLife: Double

    public init(x: Double, life: Double, maxLife: Double) {
        self.x = x; self.life = life; self.maxLife = maxLife
    }
}

/// 落地微尘粒子
public struct ComposerStatusBarPetDust: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var vx: Double
    public var vy: Double
    public var radius: Double
    public var life: Double
    public var maxLife: Double

    public init(
        x: Double, y: Double, vx: Double, vy: Double,
        radius: Double, life: Double, maxLife: Double
    ) {
        self.x = x; self.y = y; self.vx = vx; self.vy = vy
        self.radius = radius; self.life = life; self.maxLife = maxLife
    }
}

/// 调工具轻拍玻璃顶缘激起的扩散波纹
public struct ComposerStatusBarPetRipple: Equatable, Sendable {
    public var x: Double
    public var radius: Double
    public var maxRadius: Double
    public var life: Double
    public var maxLife: Double

    public init(x: Double, radius: Double, maxRadius: Double, life: Double, maxLife: Double) {
        self.x = x; self.radius = radius; self.maxRadius = maxRadius
        self.life = life; self.maxLife = maxLife
    }
}

/// 各品种萌宠体型基准参数（单位 pt）
public struct ComposerStatusBarPetBodyMetrics: Equatable, Sendable {
    public let bodyLen: Double
    public let bodyH: Double
    public let legLen: Double
    public let earSize: Double

    public static func metrics(for companion: ComposerStatusBarPetCompanion) -> Self {
        switch companion {
        case .off, .orangeCat, .blackCat, .calicoCat:
            return Self(bodyLen: 21.0, bodyH: 10.5, legLen: 6.5, earSize: 5.5)
        case .ragdollCat:
            return Self(bodyLen: 21.5, bodyH: 10.5, legLen: 6.5, earSize: 5.5)
        case .corgi:
            return Self(bodyLen: 23.0, bodyH: 11.0, legLen: 4.5, earSize: 6.8)
        case .shiba:
            return Self(bodyLen: 21.5, bodyH: 10.8, legLen: 6.4, earSize: 5.8)
        case .husky, .goldenRetriever:
            return Self(bodyLen: 22.5, bodyH: 10.8, legLen: 6.6, earSize: 5.6)
        case .westernZombie, .chineseZombie, .basketballChick:
            return Self(bodyLen: 15.0, bodyH: 12.6, legLen: 5.6, earSize: 5.0)
        case .westernSantaSleigh, .aobaiSleigh:
            return Self(bodyLen: 60.0, bodyH: 18.0, legLen: 6.0, earSize: 5.0)
        }
    }
}

/// 单帧全身骨骼运动学结果（收敛摆幅，保证稳健贴地）
public struct ComposerStatusBarPetKinematics: Equatable, Sendable {
    public let bodyY: Double
    public let bodyPitch: Double
    public let headX: Double
    public let headY: Double
    public let frontLegA: Double
    public let frontLegB: Double
    public let backLegA: Double
    public let backLegB: Double
    public let earTilt: Double
}

/// 单帧仿真输入上下文
public struct ComposerStatusBarPetStepInput: Equatable, Sendable {
    public let dt: Double
    public let barWidth: Double
    public let activityState: LiveActivityState
    public let streamTps: Double
    public let splitGap: ComposerStatusBarSplitGap?
    public let isCriticalContext: Bool
    public let reduceMotion: Bool
    public let sessionSwitchToken: Int
    public let conversationId: String
    public let celebrationStyle: ComposerStatusBarPetCelebrationStyle
    public let customPet: CustomPetDefinition?
    public let companion: ComposerStatusBarPetCompanion
    public let petScale: Double
    public let aobaiPullMode: AobaiSleighPullMode

    public init(
        dt: Double,
        barWidth: Double,
        activityState: LiveActivityState,
        streamTps: Double,
        splitGap: ComposerStatusBarSplitGap? = nil,
        isCriticalContext: Bool = false,
        reduceMotion: Bool = false
    ) {
        self.dt = dt
        self.barWidth = barWidth
        self.activityState = activityState
        self.streamTps = streamTps
        self.splitGap = splitGap
        self.isCriticalContext = isCriticalContext
        self.reduceMotion = reduceMotion
        self.sessionSwitchToken = 0
        self.conversationId = ""
        self.celebrationStyle = .tieredCeremony
        self.customPet = nil
        self.companion = .husky
        self.petScale = 1.0
        self.aobaiPullMode = .defaultMode
    }

    public init(
        dt: Double,
        barWidth: Double,
        activityState: LiveActivityState,
        streamTps: Double,
        splitGap: ComposerStatusBarSplitGap? = nil,
        isCriticalContext: Bool = false,
        reduceMotion: Bool = false,
        sessionSwitchToken: Int = 0,
        conversationId: String = "",
        celebrationStyle: ComposerStatusBarPetCelebrationStyle = .tieredCeremony,
        customPet: CustomPetDefinition? = nil,
        companion: ComposerStatusBarPetCompanion = .husky,
        petScale: Double = 1.0,
        aobaiPullMode: AobaiSleighPullMode = .defaultMode
    ) {
        self.dt = dt
        self.barWidth = barWidth
        self.activityState = activityState
        self.streamTps = streamTps
        self.splitGap = splitGap
        self.isCriticalContext = isCriticalContext
        self.reduceMotion = reduceMotion
        self.sessionSwitchToken = sessionSwitchToken
        self.conversationId = conversationId
        self.celebrationStyle = celebrationStyle
        self.customPet = customPet
        self.companion = companion
        self.petScale = petScale
        self.aobaiPullMode = aobaiPullMode
    }
}
