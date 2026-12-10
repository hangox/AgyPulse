import CoreGraphics
import Foundation

/// 窗口右上角萌宠单帧驱动输入上下文（零 AppKit/UI 依赖）
public struct CornerPetTickInput: Equatable, Sendable {
    public var dt: TimeInterval
    public var spec: CornerPetRigSpec
    public var pointerNormalizedInStage: CGPoint?
    public var staticPointerNormalizedInStage: CGPoint?
    public var isPointerInsideAlphaBody: Bool
    public var isPointerNearWindowCornerControls: Bool
    public var eyeTrackingEnabled: Bool
    public var avoidWindowCornerControls: Bool
    public var aiState: CornerPetAIState
    public var typingReactionEnabled: Bool
    public var isSideEdgeDock: Bool
    public var canPatrolHorizontally: Bool
    public var isPointerNearPetAvoidanceZone: Bool
    public var isPointerRecentlyMoved: Bool

    public init(
        dt: TimeInterval,
        spec: CornerPetRigSpec,
        pointerNormalizedInStage: CGPoint? = nil,
        staticPointerNormalizedInStage: CGPoint? = nil,
        isPointerInsideAlphaBody: Bool = false,
        isPointerNearWindowCornerControls: Bool = false,
        eyeTrackingEnabled: Bool = true,
        avoidWindowCornerControls: Bool = false,
        aiState: CornerPetAIState = .idle,
        typingReactionEnabled: Bool = true,
        isSideEdgeDock: Bool = false,
        canPatrolHorizontally: Bool = true,
        isPointerNearPetAvoidanceZone: Bool = false,
        isPointerRecentlyMoved: Bool = true
    ) {
        self.dt = dt
        self.spec = spec
        self.pointerNormalizedInStage = pointerNormalizedInStage
        self.staticPointerNormalizedInStage = staticPointerNormalizedInStage
        self.isPointerInsideAlphaBody = isPointerInsideAlphaBody
        self.isPointerNearWindowCornerControls = isPointerNearWindowCornerControls
        self.eyeTrackingEnabled = eyeTrackingEnabled
        self.avoidWindowCornerControls = avoidWindowCornerControls
        self.aiState = aiState
        self.typingReactionEnabled = typingReactionEnabled
        self.isSideEdgeDock = isSideEdgeDock
        self.canPatrolHorizontally = canPatrolHorizontally
        self.isPointerNearPetAvoidanceZone = isPointerNearPetAvoidanceZone
        self.isPointerRecentlyMoved = isPointerRecentlyMoved
    }
}

/// 窗口右上角萌宠单帧输出渲染快照（供 Core Animation 图层树直接映射）
public struct CornerPetRenderSnapshot: Equatable, Sendable {
    public var behaviorState: CornerPetBehaviorState
    public var leftPupilOffsetNormalized: CGPoint
    public var rightPupilOffsetNormalized: CGPoint
    public var pupilScale: Double
    public var eyelidClosure: Double
    public var isHappySquint: Bool
    public var breathingScaleX: Double
    public var breathingScaleY: Double
    public var peekSinkNormalizedY: Double
    public var bounceOffsetNormalizedY: Double
    public var headTiltRadians: Double
    public var particlePulseCount: Int
    public var particleIntensity: Double
    public var showHappyOverlay: Bool
    public var showSleepOverlay: Bool

    // MARK: - v2 多动作状态图扩展字段（默认兼容 v1 单图模式）

    public var activeSpriteKey: CornerPetSpriteKey
    public var activeLedgeAnchorNormalizedY: Double
    public var activeDisplayWidthScale: Double
    public var horizontalFlip: Bool
    public var patrolPhase: CornerPetPatrolPhase
    public var patrolTravelProgress: Double
    public var headLookOffsetNormalized: CGPoint
    public var roofPetEchoPulseCount: Int

    // MARK: - v3 120Hz 拆层微表情与 24fps 透明视频演出扩展字段

    public var earLeftTiltRadians: Double = 0.0
    public var earRightTiltRadians: Double = 0.0
    public var pawLeftLiftNormalizedY: Double = 0.0
    public var pawRightLiftNormalizedY: Double = 0.0
    public var eyeSparkleOpacity: Double = 0.0
    public var eyeDrowsyOpacity: Double = 0.0
    public var mouthFocusOpacity: Double = 0.0
    public var mouthYawnOpacity: Double = 0.0
    public var activeVideoClip: CornerPetActiveVideoClip = .none
    public var videoPlaybackToken: Int = 0
    public var wallRetractProgress: Double = 0.0
    public var topEdgeExtraPeekRatio: Double = 0.0
    public var eyelidStyle: CornerPetEyelidStyle = .naturalBlink

    public static let initial = CornerPetRenderSnapshot(
        behaviorState: .idle,
        leftPupilOffsetNormalized: .zero,
        rightPupilOffsetNormalized: .zero,
        pupilScale: 1.0,
        eyelidClosure: 0.0,
        isHappySquint: false,
        breathingScaleX: 1.0,
        breathingScaleY: 1.0,
        peekSinkNormalizedY: 0.0,
        bounceOffsetNormalizedY: 0.0,
        headTiltRadians: 0.0,
        particlePulseCount: 0,
        particleIntensity: 0.0,
        showHappyOverlay: false,
        showSleepOverlay: false,
        activeSpriteKey: .peekIdle,
        activeLedgeAnchorNormalizedY: 0.9219,
        activeDisplayWidthScale: 1.0,
        horizontalFlip: false,
        patrolPhase: .none,
        patrolTravelProgress: 0.0,
        headLookOffsetNormalized: .zero,
        roofPetEchoPulseCount: 0
    )
}

/// 窗口右上角萌宠面板与屏幕安全区几何求解结果（Cocoa 左下角坐标系）
public struct CornerPetSolvedLayout: Equatable, Sendable {
    /// 宠物在 Cocoa 全局屏幕坐标系中的透明面板矩形（含恒定包络与底部招手安全区）
    public let petFrameCocoa: CGRect
    /// 宿主窗口右上角控制按钮避让热区（Cocoa 全局屏幕坐标系）
    public let cornerControlsHotzoneCocoa: CGRect
    /// 常态基础尺寸（未乘包络扩边倍率，用于精确锚定精灵与窗沿位置）
    public let baseStageSize: CGSize
    /// 面板局部顶左上坐标系中，宿主窗口顶沿所处的固定 Y 像素位置
    public let ledgeLineLocalY: CGFloat
    /// 经由安全区评估后当前生效的宿主贴边方位
    public let resolvedEdge: CornerPetResolvedDockEdge
    /// 是否使用侧边专属「从墙后正立探头」贴图规范
    public let usesDedicatedSidePeek: Bool
    /// 侧边专属模式下，面板局部顶左上坐标系中墙/窗沿垂直分割线的 X 像素位置
    public let sideWallLineLocalX: CGFloat?
    /// 经过屏幕安全区钳位后的有效面板原点
    public var panelOriginCocoa: CGPoint { petFrameCocoa.origin }
    /// 宠物舞台包络尺寸（pt）
    public var stageSize: CGSize { petFrameCocoa.size }

    public init(
        petFrameCocoa: CGRect,
        cornerControlsHotzoneCocoa: CGRect,
        baseStageSize: CGSize? = nil,
        ledgeLineLocalY: CGFloat? = nil,
        resolvedEdge: CornerPetResolvedDockEdge = .topRight,
        usesDedicatedSidePeek: Bool = false,
        sideWallLineLocalX: CGFloat? = nil
    ) {
        self.petFrameCocoa = petFrameCocoa
        self.cornerControlsHotzoneCocoa = cornerControlsHotzoneCocoa
        self.baseStageSize = baseStageSize ?? petFrameCocoa.size
        self.ledgeLineLocalY = ledgeLineLocalY ?? petFrameCocoa.height
        self.resolvedEdge = resolvedEdge
        self.usesDedicatedSidePeek = usesDedicatedSidePeek
        self.sideWallLineLocalX = sideWallLineLocalX
    }
}

/// 窗口右上角萌宠几何锚点、屏幕边界安全钳位与坐标归一化纯函数规划器
public enum CornerPetGeometryPlanner {
    /// 屏幕顶部/左右安全内边距（避免贴死屏幕边或被刘海/菜单栏直接切顶）
    public static let screenSafetyMarginPt: CGFloat = 4
    /// 宿主右上角控制热区宽度与高度（覆盖标题栏右上角按钮带，供可选避让触发）
    public static let cornerControlsHotzoneWidthPt: CGFloat = 172
    public static let cornerControlsHotzoneHeightPt: CGFloat = 48

    /// 根据宿主窗口 Frame、骨骼规格、尺寸预设及所在屏幕可见区域，求解宠物透明面板贴边矩形
    public static func solveLayout(
        hostFrameCocoa: CGRect,
        spec: CornerPetRigSpec,
        sizePreset: CornerPetSizePreset,
        visibleScreenFrame: CGRect?
    ) -> CornerPetSolvedLayout {
        solveLayout(
            hostFrameCocoa: hostFrameCocoa,
            spec: spec,
            scale: sizePreset.scaleFactor,
            visibleScreenFrame: visibleScreenFrame
        )
    }

    /// 根据宿主窗口 Frame、骨骼规格、连续缩放倍率及所在屏幕可见区域，求解恒定包络透明面板贴边矩形
    ///
    /// - 当 `spec.multiState != nil` 时，透明面板采用能完整容纳 1.24x 奔跑宽度与向下探爪招手的恒定包络尺寸，
    ///   同时确保 `ledgeLineLocalY` 处的窗沿接触线严格落在 `hostFrameCocoa.maxY` 上沿，全程绝不改面板宽高。
    struct TopLayoutMetrics {
        let stageWidth: CGFloat
        let stageHeight: CGFloat
        let pawDistanceFromBottom: CGFloat
        let ledgeLocalY: CGFloat
        let originX: CGFloat
        let topTransparentReserve: CGFloat
    }

    static func computeTopLayoutMetrics(
        hostFrameCocoa: CGRect,
        spec: CornerPetRigSpec,
        baseSize: CGSize,
        insetPt: CGFloat
    ) -> TopLayoutMetrics {
        let baseWidth = baseSize.width
        let baseHeight = baseSize.height
        let pawFromTopRatio = CGFloat(min(max(spec.pawAnchorNormalizedY, 0.1), 1.0))
        guard let multi = spec.multiState else {
            let pawFromBottom = (1.0 - pawFromTopRatio) * baseHeight
            return TopLayoutMetrics(
                stageWidth: baseWidth,
                stageHeight: baseHeight,
                pawDistanceFromBottom: pawFromBottom,
                ledgeLocalY: pawFromTopRatio * baseHeight,
                originX: hostFrameCocoa.maxX - insetPt - baseWidth,
                topTransparentReserve: 0
            )
        }
        let envScale = CGFloat(max(1.0, multi.envelopeWidthScale))
        let stageWidth = (baseWidth * envScale).rounded()
        let maxSpriteHeight = (baseHeight * envScale).rounded()
        let bottomReserve = (baseHeight * CGFloat(max(0, multi.bottomOverhangReserveNormalizedY))).rounded()
        let stageHeight = maxSpriteHeight + bottomReserve
        let sideSlack = (stageWidth - baseWidth) * 0.5
        let originX = hostFrameCocoa.maxX - insetPt - baseWidth - sideSlack
        let pawFromBottom = bottomReserve + (1.0 - pawFromTopRatio) * baseHeight
        let ledgeY = stageHeight - pawFromBottom
        let topReserve = spec.layeredRig != nil
            ? max(0, ledgeY - (baseHeight * 0.48).rounded())
            : max(0, maxSpriteHeight - baseHeight)
        return TopLayoutMetrics(
            stageWidth: stageWidth,
            stageHeight: stageHeight,
            pawDistanceFromBottom: pawFromBottom,
            ledgeLocalY: ledgeY,
            originX: originX,
            topTransparentReserve: topReserve
        )
    }

    public static func solveLayout(
        hostFrameCocoa: CGRect,
        spec: CornerPetRigSpec,
        scale: Double,
        visibleScreenFrame: CGRect?
    ) -> CornerPetSolvedLayout {
        let clampedScale = CGFloat(CornerPetPreferences.clampScale(scale))
        let baseSize = CGSize(
            width: max(48, (CGFloat(spec.baseWidthPt) * clampedScale).rounded()),
            height: max(32, (CGFloat(spec.baseHeightPt) * clampedScale).rounded())
        )
        let metrics = computeTopLayoutMetrics(
            hostFrameCocoa: hostFrameCocoa,
            spec: spec,
            baseSize: baseSize,
            insetPt: CGFloat(spec.rightEdgeInsetPt) * clampedScale
        )
        let rawOriginY = hostFrameCocoa.maxY - metrics.pawDistanceFromBottom
        let stageSize = CGSize(width: metrics.stageWidth, height: metrics.stageHeight)
        let clamped = clampOriginToVisibleScreen(
            originX: metrics.originX,
            originY: rawOriginY,
            stageSize: stageSize,
            topTransparentReserve: metrics.topTransparentReserve,
            visibleScreenFrame: visibleScreenFrame
        )
        let clampDeltaY = max(0, rawOriginY - clamped.y)
        let finalLedgeLocalY = clampDeltaY > 0.25 ? max(24.0, metrics.ledgeLocalY - clampDeltaY) : metrics.ledgeLocalY
        let petFrame = CGRect(x: clamped.x.rounded(), y: clamped.y.rounded(), width: stageSize.width, height: stageSize.height)
        return CornerPetSolvedLayout(
            petFrameCocoa: petFrame,
            cornerControlsHotzoneCocoa: cornerControlsHotzone(for: hostFrameCocoa),
            baseStageSize: baseSize,
            ledgeLineLocalY: finalLedgeLocalY,
            resolvedEdge: .topRight
        )
    }

    /// 供同模块扩展复用屏幕安全区钳位（允许顶部奔跑冗余区延伸至屏顶外，不把主体压入标题栏）
    static func clampOriginToVisibleScreen(
        originX: CGFloat,
        originY: CGFloat,
        stageSize: CGSize,
        topTransparentReserve: CGFloat = 0,
        visibleScreenFrame: CGRect?
    ) -> CGPoint {
        var nextX = originX
        var nextY = originY
        if let screen = visibleScreenFrame, !screen.isEmpty {
            let maxOriginX = screen.maxX - screenSafetyMarginPt - stageSize.width
            let minOriginX = screen.minX + screenSafetyMarginPt
            if minOriginX <= maxOriginX {
                nextX = min(max(nextX, minOriginX), maxOriginX)
            } else {
                nextX = screen.minX + (screen.width - stageSize.width) * 0.5
            }

            let effectiveHeight = max(32, stageSize.height - max(0, topTransparentReserve))
            let maxOriginY = screen.maxY - screenSafetyMarginPt - effectiveHeight
            let minOriginY = screen.minY + screenSafetyMarginPt
            if minOriginY <= maxOriginY {
                nextY = min(max(nextY, minOriginY), maxOriginY)
            } else {
                nextY = maxOriginY
            }
        }
        return CGPoint(x: nextX, y: nextY)
    }

    /// 计算完成态巡游期间任意 `patrolProgress` (0...1) 对应的透明面板水平原点 X
    public static func patrolOriginX(
        layout: CornerPetSolvedLayout,
        hostFrameCocoa: CGRect,
        patrolProgress: Double,
        greetStopNormalizedX: Double,
        visibleScreenFrame: CGRect?
    ) -> CGFloat {
        let baseOriginX = layout.panelOriginCocoa.x
        let panelWidth = layout.stageSize.width
        let clampedProgress = CGFloat(min(max(patrolProgress, 0.0), 1.0))
        guard clampedProgress > 0.0001 else {
            return baseOriginX
        }
        let targetCenterNorm = CGFloat(min(max(greetStopNormalizedX, 0.12), 0.85))
        var greetOriginX = hostFrameCocoa.minX + hostFrameCocoa.width * targetCenterNorm - panelWidth * 0.5
        if let screen = visibleScreenFrame, !screen.isEmpty {
            let minX = screen.minX + screenSafetyMarginPt
            let maxX = screen.maxX - screenSafetyMarginPt - panelWidth
            if minX <= maxX {
                greetOriginX = min(max(greetOriginX, minX), maxX)
            }
        }
        let rawX = baseOriginX + (greetOriginX - baseOriginX) * clampedProgress
        return rawX.rounded()
    }

    /// 计算宿主窗口右上角控制热区（Cocoa 全局坐标系）
    public static func cornerControlsHotzone(for hostFrameCocoa: CGRect) -> CGRect {
        let width = min(cornerControlsHotzoneWidthPt, max(0, hostFrameCocoa.width * 0.45))
        let height = min(cornerControlsHotzoneHeightPt, max(0, hostFrameCocoa.height * 0.35))
        return CGRect(
            x: hostFrameCocoa.maxX - width,
            y: hostFrameCocoa.maxY - height,
            width: width,
            height: height
        )
    }

    /// 将 Cocoa 全局鼠标坐标转换为宠物舞台顶左上归一化坐标（支持舞台外值供眼神追踪与捕猎）
    public static func normalizedPointInStage(
        screenPointCocoa: CGPoint,
        petFrameCocoa: CGRect
    ) -> CGPoint? {
        normalizedPointInStage(
            screenPointCocoa: screenPointCocoa,
            petFrameCocoa: petFrameCocoa,
            resolvedEdge: .topRight
        )
    }
}
