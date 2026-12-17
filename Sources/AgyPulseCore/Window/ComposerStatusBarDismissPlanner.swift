import CoreGraphics
import Foundation

/// 状态条向下沉降淡出的触发原因
public enum ComposerStatusBarDismissReason: Equatable, Sendable {
    case hostTransition
    case popupAvoidance
    case composerRelocation
}

/// 状态条消失时的「向下沉降淡出」离场轨迹规划
public struct ComposerStatusBarDismissPlan: Equatable, Sendable {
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

/// 状态条离场动画规划扩展（与向上浮现互为物理镜像，Reduce Motion 下回退为原地淡出）
public extension ComposerStatusBarRevealPlanner {
    static func planDismiss(
        currentOrigin: CGPoint,
        reason: ComposerStatusBarDismissReason,
        reduceMotion: Bool,
        dropOffsetPt: Double = AgyMotion.statusBarDismissDropOffsetPt
    ) -> ComposerStatusBarDismissPlan {
        let duration: Double
        switch reason {
        case .hostTransition:
            duration = AgyMotion.statusBarHostDismissFadeOutSec
        case .popupAvoidance:
            duration = AgyMotion.statusBarPopupDismissFadeOutSec
        case .composerRelocation:
            duration = AgyMotion.statusBarRelocationDismissFadeOutSec
        }
        guard !reduceMotion else {
            return ComposerStatusBarDismissPlan(
                shouldSlide: false,
                startOrigin: currentOrigin,
                targetOrigin: currentOrigin,
                fadeDuration: duration
            )
        }
        return ComposerStatusBarDismissPlan(
            shouldSlide: true,
            startOrigin: currentOrigin,
            targetOrigin: CGPoint(x: currentOrigin.x, y: currentOrigin.y - CGFloat(dropOffsetPt)),
            fadeDuration: duration
        )
    }

    static func planDismiss(
        currentOrigin: CGPoint,
        isPopupAvoidance: Bool,
        reduceMotion: Bool,
        dropOffsetPt: Double = AgyMotion.statusBarDismissDropOffsetPt
    ) -> ComposerStatusBarDismissPlan {
        planDismiss(
            currentOrigin: currentOrigin,
            reason: isPopupAvoidance ? .popupAvoidance : .hostTransition,
            reduceMotion: reduceMotion,
            dropOffsetPt: dropOffsetPt
        )
    }
}
