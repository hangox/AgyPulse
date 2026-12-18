import CoreGraphics
import Foundation

/// 龙舟单人 ⇄ 组队转场阶段
public enum SwarmBoatTransitionPhase: String, Equatable, Sendable {
    case hidden
    case entering
    case cruising
    case exiting
}

/// 龙舟 Leader 敲鼓触发的鼓面声波弧
public struct SwarmDrumWave: Equatable, Sendable, Identifiable {
    public let id: UUID
    public var elapsed: Double
    public var duration: Double

    public var progress: Double {
        min(1.0, max(0.0, elapsed / max(0.01, duration)))
    }

    public init(
        id: UUID = UUID(),
        elapsed: Double = 0,
        duration: Double = 0.48
    ) {
        self.id = id
        self.elapsed = elapsed
        self.duration = duration
    }
}

/// 赛博银钛透明龙舟 2.5D 拆件纯计算几何单一真源（以船尾在左 -X、龙头在右 +X 为局部坐标系）
public struct SwarmDragonBoatMetrics: Equatable, Sendable {
    public static let boatHeight: Double = 39.0
    public static let frontRimRatio: Double = 302.0 / 396.0
    public static let capScale: Double = 0.60
    public static let sternAspect: Double = 368.0 / 396.0
    public static let bowAspect: Double = 369.0 / 396.0
    public static let drumAreaWidth: Double = 28.0
    public static let lanternFromBowEdge: Double = 12.0
    public static let lanternYRatio: Double = 218.0 / 396.0

    public let crewCount: Int
    public let seatSpacing: Double
    public let sternWidth: Double
    public let midWidth: Double
    public let bowWidth: Double
    public let totalWidth: Double
    public let frontRimOffset: Double
    public let drumLocalX: Double
    public let seatLocalXs: [Double]

    /// 按总船员数计算龙舟伸缩尺寸与 Leader/红鼓/桨手局部 X 坐标
    public static func compute(crewCount: Int) -> SwarmDragonBoatMetrics {
        let safeCount = max(1, crewCount)
        let spacing = safeCount <= 4 ? 24.0 : 20.5
        let sternW = boatHeight * sternAspect * capScale
        let bowW = boatHeight * bowAspect * capScale
        let paddlersCount = max(1, safeCount - 1)
        // 为 Leader 与 1 号桨手之间留出一个完整人的空位放置红鼓，后排桨手整体后移一个 spacing
        let midW = max(68.0, Double(paddlersCount + 1) * spacing + drumAreaWidth + 10.0)
        let totalW = sternW + midW + bowW
        let midLeftX = -totalW * 0.5 + sternW
        let midRightX = midLeftX + midW
        let leaderLocalX = midRightX - 5.5
        let drumLocalX = leaderLocalX - 15.5
        var seatXs: [Double] = [leaderLocalX]
        if safeCount > 1 {
            for idx in 1 ..< safeCount {
                seatXs.append(drumLocalX - 12.0 - spacing - Double(idx - 1) * spacing)
            }
        }
        return SwarmDragonBoatMetrics(
            crewCount: safeCount,
            seatSpacing: spacing,
            sternWidth: sternW,
            midWidth: midW,
            bowWidth: bowW,
            totalWidth: totalW,
            frontRimOffset: boatHeight * frontRimRatio,
            drumLocalX: drumLocalX,
            seatLocalXs: seatXs
        )
    }
}

/// 龙舟上的单个成员座位运行时状态
public struct SwarmBoatSeat: Equatable, Sendable, Identifiable {
    public var memberName: String
    public var role: String
    public var conversationId: String
    public var companion: ComposerStatusBarPetCompanion
    public var isHost: Bool
    public var isCustomHostPet: Bool
    public var activity: SwarmMemberActivity
    public var workKind: SwarmMemberWorkKind
    public var workLabel: String
    public var localOffsetX: Double
    public var worldX: Double
    public var spotlightAlpha: Double
    public var popBounce: Double
    public var pawPhase: Double
    public var isFocused: Bool

    public var id: String { memberName }

    public init(
        memberName: String,
        role: String,
        conversationId: String,
        companion: ComposerStatusBarPetCompanion,
        isHost: Bool = false,
        isCustomHostPet: Bool = false,
        activity: SwarmMemberActivity,
        workKind: SwarmMemberWorkKind = .idle,
        workLabel: String = "",
        localOffsetX: Double = 0,
        worldX: Double = 0,
        spotlightAlpha: Double = 0,
        popBounce: Double = 0,
        pawPhase: Double = 0,
        isFocused: Bool = false
    ) {
        self.memberName = memberName
        self.role = role
        self.conversationId = conversationId
        self.companion = companion
        self.isHost = isHost
        self.isCustomHostPet = isCustomHostPet
        self.activity = activity
        self.workKind = workKind
        self.workLabel = workLabel
        self.localOffsetX = localOffsetX
        self.worldX = worldX
        self.spotlightAlpha = spotlightAlpha
        self.popBounce = popBounce
        self.pawPhase = pawPhase
        self.isFocused = isFocused
    }
}

/// 成员之间交接工作时的聚光灯平滑扫灯轨迹
public struct SwarmSpotlightSweep: Equatable, Sendable, Identifiable {
    public let id: UUID
    public var senderName: String
    public var targetName: String
    public var fromOffsetX: Double
    public var toOffsetX: Double
    public var workKind: SwarmMemberWorkKind
    public var elapsed: Double
    public var duration: Double

    public var progress: Double {
        min(1.0, max(0.0, elapsed / max(0.01, duration)))
    }

    /// 带轻过冲阻尼的平滑扫灯位置偏移（相对龙舟中心，未镜像坐标）
    public var currentOffsetX: Double {
        let x = progress
        let c1 = 1.25
        let c3 = c1 + 1.0
        let eased = 1.0 + c3 * pow(x - 1.0, 3.0) + c1 * pow(x - 1.0, 2.0)
        return fromOffsetX + (toOffsetX - fromOffsetX) * eased
    }

    public init(
        id: UUID = UUID(),
        senderName: String,
        targetName: String,
        fromOffsetX: Double,
        toOffsetX: Double,
        workKind: SwarmMemberWorkKind,
        elapsed: Double = 0,
        duration: Double = 0.65
    ) {
        self.id = id
        self.senderName = senderName
        self.targetName = targetName
        self.fromOffsetX = fromOffsetX
        self.toOffsetX = toOffsetX
        self.workKind = workKind
        self.elapsed = elapsed
        self.duration = duration
    }
}

/// 聚光灯点名或广播触发的船舱扩散光环涟漪
public struct SwarmSpotlightRipple: Equatable, Sendable, Identifiable {
    public let id: UUID
    public var memberName: String
    public var localOffsetX: Double
    public var workKind: SwarmMemberWorkKind
    public var elapsed: Double
    public var duration: Double

    public var progress: Double {
        min(1.0, max(0.0, elapsed / max(0.01, duration)))
    }

    public init(
        id: UUID = UUID(),
        memberName: String,
        localOffsetX: Double,
        workKind: SwarmMemberWorkKind,
        elapsed: Double = 0,
        duration: Double = 0.75
    ) {
        self.id = id
        self.memberName = memberName
        self.localOffsetX = localOffsetX
        self.workKind = workKind
        self.elapsed = elapsed
        self.duration = duration
    }
}

/// Swarm「中国龙舟 + Leader 船头擂鼓 + 聚光灯点名」整体物理与舞台状态
public struct SwarmBoatState: Equatable, Sendable {
    public static let enterDuration: Double = 1.50
    public static let exitDuration: Double = 1.32
    public static let maxActiveSweeps: Int = 2
    public static let maxDrumWaves: Int = 4

    public var isVisible: Bool = false
    public var visibility: Double = 0
    public var transitionPhase: SwarmBoatTransitionPhase = .hidden
    public var transitionElapsed: Double = 0
    public var activeEnterDuration: Double = SwarmBoatState.enterDuration
    public var activeExitDuration: Double = SwarmBoatState.exitDuration
    public var isForcedExit: Bool = false
    public var centerX: Double = 160
    public var direction: Double = 1
    public var speed: Double = 0
    public var bobPhase: Double = 0
    public var pitch: Double = 0
    public var jumpY: Double = 0
    public var jumpProgress: Double = 0
    public var isJumpingGap: Bool = false
    public var shakeTimer: Double = 0
    public var hullWidth: Double = 128
    public var seatSpacing: Double = 24
    public var drumLocalX: Double = 0
    public var seats: [SwarmBoatSeat] = []
    public var activeSweeps: [SwarmSpotlightSweep] = []
    public var ripples: [SwarmSpotlightRipple] = []
    public var drumWaves: [SwarmDrumWave] = []
    public var lastDrumBeatIndex: Int = -1
    public var clockSec: Double = 0

    public init() {}

    /// 按队伍人数自适应「Leader 先擂鼓·队友接力登舟」入场时长
    public static func effectiveEnterDuration(crewCount: Int) -> Double {
        if crewCount <= 2 { return 0.96 }
        if crewCount == 3 { return 1.15 }
        if crewCount == 4 { return 1.35 }
        return enterDuration
    }

    /// 按队伍人数自适应「全员收队·依次离舟」退场时长（上限严格 < 1.40s 以保证及时收尾）
    public static func effectiveExitDuration(crewCount: Int) -> Double {
        if crewCount <= 2 { return 1.12 }
        if crewCount == 3 { return 1.22 }
        return exitDuration
    }

    /// 当前入场或退场转场的归一化进度 [0, 1]
    public var transitionProgress: Double {
        switch transitionPhase {
        case .hidden:
            return 0.0
        case .entering:
            return min(1.0, max(0.0, transitionElapsed / max(0.01, activeEnterDuration)))
        case .cruising:
            return 1.0
        case .exiting:
            return min(1.0, max(0.0, transitionElapsed / max(0.01, activeExitDuration)))
        }
    }

    /// 龙舟朝向符号（+1 龙头朝右，-1 龙头朝左）
    public var directionSign: Double {
        direction >= 0 ? 1.0 : -1.0
    }

    /// 将船体局部 X 偏移（船尾 -X -> 龙头 +X）按航向映射为状态条世界 X 坐标
    public func worldX(forLocalOffsetX localOffsetX: Double, petScale: Double) -> Double {
        centerX + localOffsetX * directionSign * max(0.5, petScale)
    }

    /// 龙舟当前整体可见交互热区（用于鼠标悬停与穿透判定）
    public func boatHitRectInBar(roofHeight: Double, petScale: Double) -> CGRect {
        let ps = max(0.5, petScale)
        let width = (hullWidth + 24.0) * ps
        let height = 46.0 * ps
        let baseY = roofHeight - jumpY * ps
        return CGRect(
            x: centerX - width * 0.5,
            y: max(0, baseY - height + 4.0 * ps),
            width: width,
            height: height
        )
    }

    /// 单个船员座位在屋顶舞台坐标系中的命中矩形（供鼠标悬停预览身份与任务）
    public func memberHitRectInBar(
        for seat: SwarmBoatSeat,
        roofHeight: Double,
        petScale: Double
    ) -> CGRect {
        let ps = max(0.5, petScale)
        let hitW = max(20.0, seatSpacing - 1.0) * ps
        let hitH = 38.0 * ps
        let baseY = roofHeight - jumpY * ps
        return CGRect(
            x: seat.worldX - hitW * 0.5,
            y: max(0, baseY - hitH),
            width: hitW,
            height: hitH
        )
    }
}
