import AgyPulseCore
import AppKit
import QuartzCore

/// 隔离 CADisplayLink 回调目标，避免强引用环并保持 @MainActor 隔离
@MainActor
private final class PetRoofDisplayLinkProxy: NSObject {
    weak var owner: PetRoofCALayerView?

    init(owner: PetRoofCALayerView) {
        self.owner = owner
        super.init()
    }

    @objc func handleDisplayLink(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.handleDisplayLinkTick(link)
    }
}

/// 屋顶萌宠与龙舟 CADisplayLink 锁 VSync 调度及动态帧率控制扩展
extension PetRoofCALayerView {
    func updateTimerAndRenderIfNeeded() {
        leaveIdleHold()
        guard let config, config.isPetEnabled, isEffectivelyVisible, !OverlayPerformance.shared.roofPaused else {
            stopTimer()
            return
        }
        if config.reduceMotion {
            stopTimer()
            stepSimulation(dt: 0.016)
            renderCurrentFrame()
            return
        }
        let target = resolvedSwarmCadence
        if displayLink == nil {
            startDisplayLink(for: target)
        } else if currentCadence != target {
            applyFrameRateRange(for: target, to: displayLink)
        }
        renderCurrentFrame()
    }

    func stopTimer() {
        leaveIdleHold()
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
        currentCadence = nil
    }

    func handleDisplayLinkTick(_ link: CADisplayLink) {
        guard let config, config.isPetEnabled, isEffectivelyVisible, !OverlayPerformance.shared.roofPaused else {
            stopTimer()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let fallbackDt = max(link.targetTimestamp - link.timestamp, 1.0 / 60.0)
        let rawDt = now - lastTickUptime
        let dt = rawDt > 0 ? min(0.05, max(1.0 / 120.0, rawDt)) : fallbackDt
        lastTickUptime = now

        stepSimulation(dt: dt)
        renderCurrentFrame()

        if parkIdlePoseIfNeeded(config) { return }
        let desired = resolvedSwarmCadence
        if desired != currentCadence {
            applyFrameRateRange(for: desired, to: displayLink)
        }
    }

    private func startDisplayLink(for cadence: ComposerStatusBarPetCadence) {
        stopTimer()
        lastTickUptime = ProcessInfo.processInfo.systemUptime
        let proxy = PetRoofDisplayLinkProxy(owner: self)
        let link = self.displayLink(target: proxy, selector: #selector(PetRoofDisplayLinkProxy.handleDisplayLink(_:)))
        applyFrameRateRange(for: cadence, to: link)
        link.add(to: .main, forMode: .common)
        displayLinkProxy = proxy
        displayLink = link
    }

    private func applyFrameRateRange(for cadence: ComposerStatusBarPetCadence, to link: CADisplayLink?) {
        currentCadence = cadence
        guard let link else { return }
        switch cadence {
        case .high:
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        case .standard:
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        case .lowPower:
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 12, preferred: 10)
        }
    }
}
