import CoreGraphics
import Foundation

/// 状态条跨位跃迁判定上下文（封装前/后输入框几何与状态条可见态）
public struct ComposerStatusBarRelocationContext: Equatable, Sendable {
    public let previousComposerFrame: CGRect?
    public let nextComposerFrame: CGRect
    public let previousLayout: ComposerStatusBarLayout?
    public let nextLayout: ComposerStatusBarLayout
    public let wasVisible: Bool
    public let isLeftMousePressed: Bool
    public let isRecoveringOpacity: Bool

    public init(
        previousComposerFrame: CGRect?,
        nextComposerFrame: CGRect,
        previousLayout: ComposerStatusBarLayout?,
        nextLayout: ComposerStatusBarLayout,
        wasVisible: Bool,
        isLeftMousePressed: Bool,
        isRecoveringOpacity: Bool
    ) {
        self.previousComposerFrame = previousComposerFrame
        self.nextComposerFrame = nextComposerFrame
        self.previousLayout = previousLayout
        self.nextLayout = nextLayout
        self.wasVisible = wasVisible
        self.isLeftMousePressed = isLeftMousePressed
        self.isRecoveringOpacity = isRecoveringOpacity
    }
}

/// 状态条跨位跃迁（先淡出再在新位置出现）时的入场轨迹规划
public struct ComposerStatusBarRelocationRevealPlan: Equatable, Sendable {
    public let shouldSlide: Bool
    public let startOrigin: CGPoint
    public let targetOrigin: CGPoint
    public let fadeDuration: Double

    public init(shouldSlide: Bool, startOrigin: CGPoint, targetOrigin: CGPoint, fadeDuration: Double) {
        self.shouldSlide = shouldSlide
        self.startOrigin = startOrigin
        self.targetOrigin = targetOrigin
        self.fadeDuration = fadeDuration
    }
}

/// 纯决策器：区分同会话内部平滑变化（打字换行/拖分隔条/圆球避让）与跨会话输入框大幅跳变（先在旧位淡出再在新位浮现）
public enum ComposerStatusBarRelocationPlanner: Sendable {
    /// 输入框跨列后旧的回底按钮位置不再有效。垂直换行不影响横向归属。
    public static func changedComposerColumn(_ previous: CGRect?, _ current: CGRect) -> Bool {
        guard let previous else { return false }
        return abs(previous.midX - current.midX) >= AgyMotion.statusBarRelocationHorizontalJumpPt
            || abs(previous.width - current.width) >= AgyMotion.statusBarRelocationHorizontalJumpPt
    }

    public static func shouldRelocateWithFade(_ context: ComposerStatusBarRelocationContext) -> Bool {
        guard context.wasVisible,
              !context.isRecoveringOpacity,
              let prevComposer = context.previousComposerFrame,
              let prevLayout = context.previousLayout else {
            return false
        }

        let deltaBottomY = abs(context.nextComposerFrame.minY - prevComposer.minY)
        let deltaMidX = abs(context.nextComposerFrame.midX - prevComposer.midX)
        let multiplier = context.isLeftMousePressed ? AgyMotion.statusBarRelocationPressedMultiplier : 1.0
        let bottomThreshold = AgyMotion.statusBarRelocationBottomJumpPt * multiplier
        let midXThreshold = AgyMotion.statusBarRelocationHorizontalJumpPt * multiplier
        if deltaBottomY >= bottomThreshold || deltaMidX >= midXThreshold {
            return true
        }

        guard !context.isLeftMousePressed else {
            return false
        }
        // 排除窄窗底部悬浮球避让上移引起的状态条高度变化，仅在输入框自身顶边与状态条同步巨变时触发重定位
        let avoidanceDelta = abs(context.nextLayout.verticalAvoidanceOffset - prevLayout.verticalAvoidanceOffset)
        let composerTopDelta = abs(context.nextComposerFrame.maxY - prevComposer.maxY)
        let barBottomDelta = abs(context.nextLayout.barFrameCocoa.minY - prevLayout.barFrameCocoa.minY)
        return avoidanceDelta <= 1.0
            && composerTopDelta >= AgyMotion.statusBarRelocationBarTopJumpThresholdPt
            && barBottomDelta >= AgyMotion.statusBarRelocationBarTopJumpThresholdPt
    }

    public static func planReveal(
        targetOrigin: CGPoint,
        reduceMotion: Bool,
        riseOffsetPt: Double = AgyMotion.statusBarRevealRiseOffsetPt
    ) -> ComposerStatusBarRelocationRevealPlan {
        guard !reduceMotion else {
            return ComposerStatusBarRelocationRevealPlan(
                shouldSlide: false,
                startOrigin: targetOrigin,
                targetOrigin: targetOrigin,
                fadeDuration: AgyMotion.statusBarRelocationReduceRevealSec
            )
        }
        return ComposerStatusBarRelocationRevealPlan(
            shouldSlide: true,
            startOrigin: CGPoint(x: targetOrigin.x, y: targetOrigin.y - CGFloat(riseOffsetPt)),
            targetOrigin: targetOrigin,
            fadeDuration: AgyMotion.statusBarRelocationRevealFadeInSec
        )
    }
}
