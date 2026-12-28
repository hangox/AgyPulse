import AgyPulseCore
import AppKit
import QuartzCore

/// 隔离 CADisplayLink 的 ObjC 回调目标，保持 @MainActor 隔离并通过弱引用防止循环引用
@MainActor
private final class DisplayLinkTargetProxy: NSObject {
    weak var animator: PanelSpringFollowAnimator?

    init(animator: PanelSpringFollowAnimator) {
        self.animator = animator
        super.init()
    }

    @objc func handleTick(_ link: CADisplayLink) {
        guard let animator else {
            link.invalidate()
            return
        }
        animator.handleTick(link)
    }
}

/// 基于 120Hz CADisplayLink 与二阶阻尼弹簧的透明伴随 NSPanel 坐标驱动器
@MainActor
final class PanelSpringFollowAnimator {
    private weak var panel: NSWindow?
    private var engine: Spring2DAnimator
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var proxy: DisplayLinkTargetProxy?

    var onFrameOrigin: ((CGPoint) -> Void)?
    var onSettled: ((CGPoint) -> Void)?

    var isAnimating: Bool {
        engine.isAnimating || displayLink != nil
    }

    init(
        panel: NSWindow,
        response: Double = AgyMotion.windowFollowSpringResponse,
        dampingRatio: Double = AgyMotion.windowFollowSpringDampingRatio
    ) {
        self.panel = panel
        self.engine = Spring2DAnimator(response: response, dampingRatio: dampingRatio)
    }

    func translate(dx: CGFloat, dy: CGFloat) {
        engine.translate(dx: dx, dy: dy)
    }

    /// 立即停止物理动画并贴合至指定坐标
    func snap(to origin: CGPoint) {
        stopDisplayLink()
        engine.snap(to: origin)
    }

    /// 启动或平滑折返物理弹簧动画（飞行途中改目标会保留瞬时速度）
    func animate(from currentOrigin: CGPoint, to targetOrigin: CGPoint) {
        if !isAnimating {
            engine.snap(to: currentOrigin)
        }
        engine.retarget(to: targetOrigin)

        guard engine.isAnimating else {
            stopDisplayLink()
            onFrameOrigin?(targetOrigin)
            onSettled?(targetOrigin)
            return
        }

        ensureDisplayLinkRunning(fallbackTarget: targetOrigin)
    }

    /// 立即终止当前帧循环并停留在当前位置
    func stop() {
        stopDisplayLink()
        engine.snap(to: engine.position)
    }

    static func occupiesSamePixel(_ lhs: CGPoint, _ rhs: CGPoint, scale: CGFloat) -> Bool {
        guard scale > 0 else { return false }
        return (lhs.x * scale).rounded() == (rhs.x * scale).rounded()
            && (lhs.y * scale).rounded() == (rhs.y * scale).rounded()
    }

    private func isSameWindowPixel(_ origin: CGPoint) -> Bool {
        guard let panel else { return false }
        return Self.occupiesSamePixel(panel.frame.origin, origin, scale: panel.backingScaleFactor)
    }

    func handleTick(_ link: CADisplayLink) {
        guard engine.isAnimating else {
            stopDisplayLink()
            onSettled?(engine.target)
            return
        }

        let now = CACurrentMediaTime()
        let fallbackStep = max(link.targetTimestamp - link.timestamp, 1.0 / 120.0)
        let dt = lastTimestamp.map { max(now - $0, 1.0 / 240.0) } ?? fallbackStep
        lastTimestamp = now

        let nextOrigin = engine.step(dt: dt)
        // 每个显示帧照常求解，只有同一物理像素内的中间帧无需再次移动窗口。收敛帧始终提交精确坐标。
        if !engine.isAnimating || !isSameWindowPixel(nextOrigin) {
            onFrameOrigin?(nextOrigin)
        }

        if !engine.isAnimating {
            let finalTarget = engine.target
            stopDisplayLink()
            onSettled?(finalTarget)
        }
    }
}

private extension PanelSpringFollowAnimator {
    func ensureDisplayLinkRunning(fallbackTarget: CGPoint) {
        guard displayLink == nil else { return }
        guard let panel else {
            engine.snap(to: fallbackTarget)
            onFrameOrigin?(fallbackTarget)
            onSettled?(fallbackTarget)
            return
        }

        let targetProxy = DisplayLinkTargetProxy(animator: self)
        let link = panel.displayLink(
            target: targetProxy,
            selector: #selector(DisplayLinkTargetProxy.handleTick(_:))
        )
        lastTimestamp = CACurrentMediaTime()
        link.add(to: .main, forMode: .common)
        proxy = targetProxy
        displayLink = link
    }

    func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        proxy = nil
        lastTimestamp = nil
    }
}
