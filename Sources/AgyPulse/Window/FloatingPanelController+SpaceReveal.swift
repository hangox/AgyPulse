import AgyPulseCore
import AppKit
import QuartzCore

/// FloatingPanelController Space 恢复原地柔和淡入与超远距离防横穿飞跃扩展
extension FloatingPanelController {
    /// 立即对齐目标坐标后的上屏逻辑：从隐藏态恢复且非交互拖拽时在目标原位柔和淡入，避免硬闪现
    func presentPanelAfterImmediateSnap(wasVisible: Bool) {
        let shouldInstantPresent = wasVisible
            || isPointerPressedOnAnchor
            || stateMachine.isDragging
            || isResizingHud
            || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        if shouldInstantPresent {
            applyEffectivePanelOpacity(animated: false, forceWhenHidden: true)
            if !panel.isVisible {
                orderPanelForCurrentMode()
            }
            return
        }

        hostTransitionGeneration &+= 1
        let revealGeneration = hostTransitionGeneration
        let targetAlpha = resolvedEffectivePanelAlpha()

        panel.alphaValue = 0
        orderPanelForCurrentMode()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = AgyMotion.hostTransitionFadeInSec
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = targetAlpha
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.hostTransitionGeneration == revealGeneration else { return }
                if abs(self.panel.alphaValue - targetAlpha) > 0.002, !self.isHostWindowTransitioning {
                    self.applyEffectivePanelOpacity(animated: false)
                }
            }
        }
    }

    /// 判断目标坐标与当前包络原点距离是否超过直接飞跃上限（> 220pt），超出时改为落位滑入避免横穿全屏
    func exceedsDirectSpringDistance(for hostFrame: CGRect) -> Bool {
        let targetOrigin = solveDockLayout(for: hostFrame).layout.panelEnvelopeFrame.origin
        let distance = hypot(targetOrigin.x - panel.frame.minX, targetOrigin.y - panel.frame.minY)
        return distance > CGFloat(AgyMotion.windowFollowMaxDirectDistancePt)
    }

    /// 判断目标宿主矩形是否引起包络窗口产生超过 0.5pt 的位移
    func hasSignificantEnvelopeDisplacement(for hostFrame: CGRect) -> Bool {
        let candidate = solveDockLayout(for: hostFrame).layout.panelEnvelopeFrame.origin
        let ref = currentLayout?.panelEnvelopeFrame.origin ?? panel.frame.origin
        return hypot(candidate.x - ref.x, candidate.y - ref.y) > 0.5
    }
}
