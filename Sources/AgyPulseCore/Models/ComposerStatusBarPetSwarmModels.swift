import Foundation

/// 屋顶多宠编队传信飞行物种类（纸飞机 / 篮球鸡传球 / 完成回报星光信封）
public enum SwarmPetProjectileKind: String, Equatable, Sendable {
    case paperPlane
    case basketballPass
    case starEnvelope
}

/// 在屋顶玻璃上空飞行的传信抛射物（y 为相对于屋顶底缘的基准高度，UI 渲染时可叠加主宠抽屉弹跳偏移）
public struct SwarmPetProjectile: Equatable, Sendable, Identifiable {
    public let id: UUID
    public var kind: SwarmPetProjectileKind
    public var senderName: String
    public var targetName: String
    public var startX: Double
    public var endX: Double
    public var x: Double
    public var y: Double
    public var progress: Double
    public var duration: Double
    public var arcHeight: Double
    public var spinAngle: Double
    public var isCompletionHint: Bool

    public init(
        id: UUID = UUID(),
        kind: SwarmPetProjectileKind,
        senderName: String,
        targetName: String,
        startX: Double,
        endX: Double,
        x: Double,
        y: Double = 0,
        progress: Double = 0,
        duration: Double = 0.55,
        arcHeight: Double = 24.0,
        spinAngle: Double = 0,
        isCompletionHint: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.senderName = senderName
        self.targetName = targetName
        self.startX = startX
        self.endX = endX
        self.x = x
        self.y = y
        self.progress = progress
        self.duration = duration
        self.arcHeight = arcHeight
        self.spinAngle = spinAngle
        self.isCompletionHint = isCompletionHint
    }
}

/// 屋顶 `@all` 或全员广播激起的扩散涟漪
public struct SwarmPetBroadcastWave: Equatable, Sendable {
    public var x: Double
    public var radius: Double
    public var maxRadius: Double
    public var life: Double
    public var maxLife: Double

    public init(
        x: Double,
        radius: Double = 4.0,
        maxRadius: Double = 56.0,
        life: Double = 0.65,
        maxLife: Double = 0.65
    ) {
        self.x = x
        self.radius = radius
        self.maxRadius = maxRadius
        self.life = life
        self.maxLife = maxLife
    }
}

/// 单个 Swarm 客宠在屋顶舞台的运行时状态
public struct SwarmPetMemberRuntime: Equatable, Sendable, Identifiable {
    public static let spawnRiseDepth: Double = 28.0
    public static let exitSinkDepth: Double = 30.0
    public static let spawnRiseDuration: Double = 0.32
    public static let exitSinkDuration: Double = 0.28

    public var memberName: String
    public var companion: ComposerStatusBarPetCompanion
    public var state: ComposerStatusBarPetState
    public var activity: SwarmMemberActivity
    public var speedFactor: Double
    /// 屋顶垂直过渡偏移（pt）：`< 0` 表示藏于状态条顶缘下方正在钻出/钻回，`0` 为稳站屋顶，`> 0` 为冒头轻弹
    public var spawnDropOffsetY: Double
    public var alpha: Double
    public var isExiting: Bool
    public var nameTagTimer: Double
    public var meetPauseTimer: Double
    public var interactionCooldown: Double
    public var conversationId: String
    public var emergeProgress: Double
    public var exitProgress: Double
    var workingPhaseTimer: Double

    public var id: String { memberName }

    /// 是否正处于从屋顶下方钻出的入场动画中
    public var isEmergingFromRoof: Bool {
        !isExiting && emergeProgress < 1.0
    }

    /// 客宠探出屋顶地平线的可见比例 [0, 1]（用于阴影与名牌顺滑显现/隐退）
    public var roofEmergenceVisibility: Double {
        min(1.0, max(0.0, 1.0 + spawnDropOffsetY / 18.0))
    }

    /// 包含钻出/钻回偏移与自身跳跃的垂直海拔（pt）
    public var totalElevationY: Double {
        state.totalElevationY + spawnDropOffsetY
    }

    public init(
        memberName: String,
        companion: ComposerStatusBarPetCompanion,
        state: ComposerStatusBarPetState,
        activity: SwarmMemberActivity,
        speedFactor: Double = 1.0,
        spawnDropOffsetY: Double = 0.0,
        alpha: Double = 1.0,
        isExiting: Bool = false,
        nameTagTimer: Double = 2.4,
        meetPauseTimer: Double = 0,
        interactionCooldown: Double = 0,
        conversationId: String = "",
        emergeProgress: Double = 1.0,
        exitProgress: Double = 0.0
    ) {
        self.memberName = memberName
        self.companion = companion
        self.state = state
        self.activity = activity
        self.speedFactor = speedFactor
        self.spawnDropOffsetY = spawnDropOffsetY
        self.alpha = alpha
        self.isExiting = isExiting
        self.nameTagTimer = nameTagTimer
        self.meetPauseTimer = meetPauseTimer
        self.interactionCooldown = interactionCooldown
        self.conversationId = conversationId
        self.emergeProgress = emergeProgress
        self.exitProgress = exitProgress
        self.workingPhaseTimer = 0
    }

    /// 从屋顶下方钻出的缓动垂直偏移（平滑钻出带 +2.6pt 轻盈冒头回弹，最终稳站 0）
    public static func emergeOffsetY(progress t: Double) -> Double {
        if t <= 0 { return -spawnRiseDepth }
        if t >= 1 { return 0.0 }
        if t < 0.78 {
            let u = t / 0.78
            let easeOut = 1.0 - pow(1.0 - u, 3.0)
            return -spawnRiseDepth + (spawnRiseDepth + 2.6) * easeOut
        }
        let u = (t - 0.78) / 0.22
        let smooth = u * u * (3.0 - 2.0 * u)
        return 2.6 * (1.0 - smooth)
    }

    /// 退场时顺着屋顶下方沉入消失的缓动偏移（前段微蓄力，随后加速潜入 -30pt）
    public static func exitOffsetY(progress t: Double) -> Double {
        if t <= 0 { return 0.0 }
        if t >= 1 { return -exitSinkDepth }
        if t < 0.18 {
            let u = t / 0.18
            return 0.8 * sin(u * .pi)
        }
        let u = (t - 0.18) / 0.82
        return -exitSinkDepth * u * u
    }

    /// 退场透明度曲线（前 65% 靠屋顶地平线真实裁剪钻入，末段顺滑收尾）
    public static func exitAlpha(progress t: Double) -> Double {
        if t < 0.65 { return 1.0 }
        return max(0.0, 1.0 - (t - 0.65) / 0.35)
    }
}

/// 主会话宠物驱动状态解析结果（确保用户选中的屋顶萌宠固定代表主会话 coordinator）
public struct SwarmHostDriverResolution: Equatable, Sendable {
    public let activityState: LiveActivityState
    public let streamTps: Double
    public let conversationId: String
    public let isViewingCoordinator: Bool
    public let focusedMemberName: String?

    public init(
        activityState: LiveActivityState,
        streamTps: Double,
        conversationId: String,
        isViewingCoordinator: Bool,
        focusedMemberName: String?
    ) {
        self.activityState = activityState
        self.streamTps = streamTps
        self.conversationId = conversationId
        self.isViewingCoordinator = isViewingCoordinator
        self.focusedMemberName = focusedMemberName
    }
}

/// 屋顶多宠编队单帧步进输入
public struct ComposerStatusBarPetSwarmStepInput: Equatable, Sendable {
    public let dt: Double
    public let barWidth: Double
    public let splitGap: ComposerStatusBarSplitGap?
    public let reduceMotion: Bool
    public let swarm: SwarmSessionSnapshot?
    public let petScale: Double
    public let activeConversationId: String
    public let activeConversationActivity: LiveActivityState?
    public let activeConversationStreamTps: Double

    public init(
        dt: Double,
        barWidth: Double,
        splitGap: ComposerStatusBarSplitGap? = nil,
        reduceMotion: Bool = false,
        swarm: SwarmSessionSnapshot?,
        petScale: Double = 1.0,
        activeConversationId: String = "",
        activeConversationActivity: LiveActivityState? = nil,
        activeConversationStreamTps: Double = 0
    ) {
        self.dt = dt
        self.barWidth = barWidth
        self.splitGap = splitGap
        self.reduceMotion = reduceMotion
        self.swarm = swarm
        self.petScale = petScale
        self.activeConversationId = activeConversationId
        self.activeConversationActivity = activeConversationActivity
        self.activeConversationStreamTps = activeConversationStreamTps
    }
}
