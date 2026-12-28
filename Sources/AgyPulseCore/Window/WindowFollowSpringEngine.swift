import CoreGraphics
import Foundation

/// 宿主窗口几何变化时的浮窗跟随决策
public enum WindowFollowDecision: Equatable, Sendable {
    /// 立即对齐目标位置（不可见首次展示，或正在手动拖拽锚点）
    case snapImmediately
    /// 宿主左键拖动窗口期间先按兵不动，等待松手再以物理动画追赶
    case deferUntilMouseRelease
    /// 松手提交或显式触发，立刻启动物理弹簧动画追随目标
    case animateSpringImmediately
    /// 非鼠标拖动引起的位移（例如快捷键平铺/代码改尺寸），经短暂防抖后平滑弹簧跟随
    case animateSpringDebounced
}

/// 根据交互与输入状态决策宿主窗口跟随策略的无状态判定器
public enum WindowFollowPolicy {
    /// 计算本次宿主几何变更应采用的跟随模式
    public static func decide(
        isPanelVisible: Bool,
        isDraggingAnchor: Bool,
        isLeftMouseButtonPressed: Bool,
        forceCommitDeferred: Bool,
        isHostWindowTransitioning: Bool = false
    ) -> WindowFollowDecision {
        if (!isPanelVisible && !isHostWindowTransitioning) || isDraggingAnchor {
            return .snapImmediately
        }
        if forceCommitDeferred {
            return .animateSpringImmediately
        }
        if isLeftMouseButtonPressed {
            return .deferUntilMouseRelease
        }
        return .animateSpringDebounced
    }
}

/// 宿主窗口移动/缩放停稳后悬浮水滴的入场动画模式
public enum WindowFollowEntryMode: Equatable, Sendable {
    /// 无障碍减少动态效果开启，直接落位并恢复显示
    case snapWithoutMotion
    /// 近距离且旧锚点中心仍在新宿主框内，从过渡前旧位置淡入并以弹簧滑向新位置
    case flyFromPreviousPosition
    /// 远距离（> 220pt）、跨屏幕或旧锚点已离开新宿主框范围，从新宿主对应停靠侧窗框边缘滑入
    case slideInFromHostEdge
}

/// 规划宿主停稳后水滴入场起跳位置与动画模式的输入上下文
public struct WindowFollowEntryInput: Equatable, Sendable {
    public let anchorCorner: AnchorCorner
    public let previousEnvelopeOrigin: CGPoint?
    public let previousAnchorCenter: CGPoint?
    public let previousScreenFrame: CGRect?
    public let targetEnvelopeOrigin: CGPoint
    public let targetAnchorCenter: CGPoint
    public let targetHostFrame: CGRect
    public let targetScreenFrame: CGRect?
    public let maxDirectDistancePt: Double
    public let edgeSlideOffsetPt: Double
    public let reduceMotion: Bool

    public init(
        anchorCorner: AnchorCorner,
        previousEnvelopeOrigin: CGPoint?,
        previousAnchorCenter: CGPoint?,
        previousScreenFrame: CGRect?,
        targetEnvelopeOrigin: CGPoint,
        targetAnchorCenter: CGPoint,
        targetHostFrame: CGRect,
        targetScreenFrame: CGRect?,
        maxDirectDistancePt: Double = AgyMotion.windowFollowMaxDirectDistancePt,
        edgeSlideOffsetPt: Double = AgyMotion.windowFollowEdgeSlideOffsetPt,
        reduceMotion: Bool = false
    ) {
        self.anchorCorner = anchorCorner
        self.previousEnvelopeOrigin = previousEnvelopeOrigin
        self.previousAnchorCenter = previousAnchorCenter
        self.previousScreenFrame = previousScreenFrame
        self.targetEnvelopeOrigin = targetEnvelopeOrigin
        self.targetAnchorCenter = targetAnchorCenter
        self.targetHostFrame = targetHostFrame
        self.targetScreenFrame = targetScreenFrame
        self.maxDirectDistancePt = maxDirectDistancePt
        self.edgeSlideOffsetPt = edgeSlideOffsetPt
        self.reduceMotion = reduceMotion
    }
}

/// 宿主停稳后水滴入场规划结果
public struct WindowFollowEntryPlan: Equatable, Sendable {
    public let mode: WindowFollowEntryMode
    public let startEnvelopeOrigin: CGPoint
    public let targetEnvelopeOrigin: CGPoint

    public init(
        mode: WindowFollowEntryMode,
        startEnvelopeOrigin: CGPoint,
        targetEnvelopeOrigin: CGPoint
    ) {
        self.mode = mode
        self.startEnvelopeOrigin = startEnvelopeOrigin
        self.targetEnvelopeOrigin = targetEnvelopeOrigin
    }
}

/// 规划宿主移动/缩放后悬浮水滴入场轨迹的无状态判定器
public enum WindowFollowEntryPlanner {
    /// 根据位移距离、是否离开新宿主窗框及是否跨屏规划起跳坐标与动画模式
    public static func planEntry(_ input: WindowFollowEntryInput) -> WindowFollowEntryPlan {
        if input.reduceMotion {
            return WindowFollowEntryPlan(
                mode: .snapWithoutMotion,
                startEnvelopeOrigin: input.targetEnvelopeOrigin,
                targetEnvelopeOrigin: input.targetEnvelopeOrigin
            )
        }

        let crossedScreen = didCrossScreen(from: input.previousScreenFrame, to: input.targetScreenFrame)
        let shouldSlideFromEdge: Bool
        if let prevCenter = input.previousAnchorCenter {
            let distance = hypot(input.targetAnchorCenter.x - prevCenter.x, input.targetAnchorCenter.y - prevCenter.y)
            let distanceExceeded = distance > input.maxDirectDistancePt
            let leftTargetHostFrame = !input.targetHostFrame.contains(prevCenter)
            shouldSlideFromEdge = crossedScreen || distanceExceeded || leftTargetHostFrame
        } else {
            shouldSlideFromEdge = true
        }

        guard !shouldSlideFromEdge, let previousOrigin = input.previousEnvelopeOrigin else {
            let edgeOffsetX = horizontalEdgeOffset(for: input.anchorCorner, magnitude: input.edgeSlideOffsetPt)
            let startOrigin = CGPoint(x: input.targetEnvelopeOrigin.x + edgeOffsetX, y: input.targetEnvelopeOrigin.y)
            return WindowFollowEntryPlan(
                mode: .slideInFromHostEdge,
                startEnvelopeOrigin: startOrigin,
                targetEnvelopeOrigin: input.targetEnvelopeOrigin
            )
        }

        return WindowFollowEntryPlan(
            mode: .flyFromPreviousPosition,
            startEnvelopeOrigin: previousOrigin,
            targetEnvelopeOrigin: input.targetEnvelopeOrigin
        )
    }

    private static func didCrossScreen(from previousScreen: CGRect?, to targetScreen: CGRect?) -> Bool {
        guard let previousScreen, let targetScreen else { return false }
        return abs(previousScreen.minX - targetScreen.minX) > 1.0
            || abs(previousScreen.minY - targetScreen.minY) > 1.0
            || abs(previousScreen.width - targetScreen.width) > 1.0
            || abs(previousScreen.height - targetScreen.height) > 1.0
    }

    private static func horizontalEdgeOffset(for corner: AnchorCorner, magnitude: Double) -> CGFloat {
        switch corner {
        case .bottomRight, .topRight:
            return CGFloat(magnitude)
        case .bottomLeft, .topLeft:
            return CGFloat(-magnitude)
        }
    }
}

/// 状态条出现时的「从下往上渐变浮现」入场轨迹规划
public struct ComposerStatusBarRevealPlan: Equatable, Sendable {
    public let shouldAnimate: Bool
    public let startOrigin: CGPoint
    public let targetOrigin: CGPoint
    public let fadeDuration: Double

    public init(shouldAnimate: Bool, startOrigin: CGPoint, targetOrigin: CGPoint, fadeDuration: Double) {
        self.shouldAnimate = shouldAnimate
        self.startOrigin = startOrigin
        self.targetOrigin = targetOrigin
        self.fadeDuration = fadeDuration
    }
}

/// 状态条出现入场动画规划器（区分隐藏态浮现/淡出恢复、稳定实时跟随与 Reduce Motion）
public enum ComposerStatusBarRevealPlanner: Sendable {
    public static func planReveal(
        targetOrigin: CGPoint,
        wasVisible: Bool,
        isRecoveringOpacity: Bool,
        isPopupRestore: Bool,
        reduceMotion: Bool,
        riseOffsetPt: Double = AgyMotion.statusBarRevealRiseOffsetPt
    ) -> ComposerStatusBarRevealPlan {
        guard (!wasVisible || isRecoveringOpacity) && !reduceMotion else {
            return ComposerStatusBarRevealPlan(
                shouldAnimate: false,
                startOrigin: targetOrigin,
                targetOrigin: targetOrigin,
                fadeDuration: 0
            )
        }
        let duration = isPopupRestore
            ? AgyMotion.statusBarPopupRevealFadeInSec
            : AgyMotion.statusBarRevealFadeInSec
        return ComposerStatusBarRevealPlan(
            shouldAnimate: true,
            startOrigin: CGPoint(x: targetOrigin.x, y: targetOrigin.y - CGFloat(riseOffsetPt)),
            targetOrigin: targetOrigin,
            fadeDuration: duration
        )
    }
}

/// 纯 Swift 二阶解析阻尼弹簧二维动画引擎（120Hz 每帧步进零抖动，支持途中重设目标并保持动量）
public struct Spring2DAnimator: Equatable, Sendable {
    public let response: Double
    public let dampingRatio: Double
    public let stopPositionEpsilon: Double
    public let stopVelocityEpsilon: Double

    public private(set) var position: CGPoint
    public private(set) var target: CGPoint
    public private(set) var velocity: CGVector
    public private(set) var isAnimating: Bool

    public init(
        initialPosition: CGPoint = .zero,
        response: Double = AgyMotion.windowFollowSpringResponse,
        dampingRatio: Double = AgyMotion.windowFollowSpringDampingRatio,
        stopPositionEpsilon: Double = AgyMotion.windowFollowStopPositionEpsilon,
        stopVelocityEpsilon: Double = AgyMotion.windowFollowStopVelocityEpsilon
    ) {
        self.response = max(response, 0.05)
        self.dampingRatio = max(dampingRatio, 0.05)
        self.stopPositionEpsilon = max(stopPositionEpsilon, 0.01)
        self.stopVelocityEpsilon = max(stopVelocityEpsilon, 0.1)
        self.position = initialPosition
        self.target = initialPosition
        self.velocity = .zero
        self.isAnimating = false
    }

    /// 画布切档时一起平移弹簧坐标原点和终点，保留速度与余下行程。
    public mutating func translate(dx: CGFloat, dy: CGFloat) {
        position.x += dx
        position.y += dy
        target.x += dx
        target.y += dy
    }

    /// 立刻贴合至目标点并清零瞬时速度
    public mutating func snap(to point: CGPoint) {
        position = point
        target = point
        velocity = .zero
        isAnimating = false
    }

    /// 设置或更新目标位置：保留当前瞬时位置与速度实现丝滑折返
    public mutating func retarget(to nextTarget: CGPoint) {
        target = nextTarget
        let distance = hypot(nextTarget.x - position.x, nextTarget.y - position.y)
        let speed = hypot(velocity.dx, velocity.dy)
        if distance <= stopPositionEpsilon && speed <= stopVelocityEpsilon {
            snap(to: nextTarget)
        } else {
            isAnimating = true
        }
    }

    /// 按单帧时间步长 `dt` 解析求解下一帧二维坐标与速度
    @discardableResult
    public mutating func step(dt: TimeInterval) -> CGPoint {
        guard isAnimating else { return position }
        let clampedDt = min(max(dt, 0.0), 1.0 / 20.0)
        guard clampedDt > 0 else { return position }

        let (nextX, nextVx) = solveAxis(
            current: position.x,
            target: target.x,
            velocity: velocity.dx,
            dt: clampedDt
        )
        let (nextY, nextVy) = solveAxis(
            current: position.y,
            target: target.y,
            velocity: velocity.dy,
            dt: clampedDt
        )

        let remainingDistance = hypot(target.x - nextX, target.y - nextY)
        let speed = hypot(nextVx, nextVy)
        if remainingDistance <= stopPositionEpsilon && speed <= stopVelocityEpsilon {
            snap(to: target)
        } else {
            position = CGPoint(x: nextX, y: nextY)
            velocity = CGVector(dx: nextVx, dy: nextVy)
        }
        return position
    }
}

private extension Spring2DAnimator {
    func solveAxis(
        current: Double,
        target: Double,
        velocity: Double,
        dt: Double
    ) -> (position: Double, velocity: Double) {
        let displacement = current - target
        let offsetAndVelocity: (Double, Double)

        if abs(dampingRatio - 1.0) < 1e-5 {
            offsetAndVelocity = solveCriticallyDamped(
                displacement: displacement,
                velocity: velocity,
                dt: dt
            )
        } else if dampingRatio < 1.0 {
            offsetAndVelocity = solveUnderDamped(
                displacement: displacement,
                velocity: velocity,
                dt: dt
            )
        } else {
            offsetAndVelocity = solveOverDamped(
                displacement: displacement,
                velocity: velocity,
                dt: dt
            )
        }
        return (target + offsetAndVelocity.0, offsetAndVelocity.1)
    }

    var naturalAngularFrequency: Double {
        (2.0 * Double.pi) / response
    }

    func solveCriticallyDamped(
        displacement y0: Double,
        velocity v0: Double,
        dt: Double
    ) -> (Double, Double) {
        let omega = naturalAngularFrequency
        let coeffB = v0 + omega * y0
        let decay = exp(-omega * dt)
        let nextY = (y0 + coeffB * dt) * decay
        let nextV = (coeffB - omega * (y0 + coeffB * dt)) * decay
        return (nextY, nextV)
    }

    func solveUnderDamped(
        displacement y0: Double,
        velocity v0: Double,
        dt: Double
    ) -> (Double, Double) {
        let omega = naturalAngularFrequency
        let zeta = dampingRatio
        let omegaD = omega * sqrt(1.0 - zeta * zeta)
        let coeffA = y0
        let coeffB = (v0 + zeta * omega * y0) / omegaD
        let decay = exp(-zeta * omega * dt)
        let cosTerm = cos(omegaD * dt)
        let sinTerm = sin(omegaD * dt)

        let nextY = decay * (coeffA * cosTerm + coeffB * sinTerm)
        let deriv = (-zeta * omega * (coeffA * cosTerm + coeffB * sinTerm))
            + (-coeffA * omegaD * sinTerm + coeffB * omegaD * cosTerm)
        return (nextY, decay * deriv)
    }

    func solveOverDamped(
        displacement y0: Double,
        velocity v0: Double,
        dt: Double
    ) -> (Double, Double) {
        let omega = naturalAngularFrequency
        let zeta = dampingRatio
        let root = sqrt(zeta * zeta - 1.0)
        let r1 = -omega * (zeta - root)
        let r2 = -omega * (zeta + root)
        let coeffA = (v0 - r2 * y0) / (r1 - r2)
        let coeffB = y0 - coeffA
        let e1 = exp(r1 * dt)
        let e2 = exp(r2 * dt)
        let nextY = coeffA * e1 + coeffB * e2
        let nextV = coeffA * r1 * e1 + coeffB * r2 * e2
        return (nextY, nextV)
    }
}
