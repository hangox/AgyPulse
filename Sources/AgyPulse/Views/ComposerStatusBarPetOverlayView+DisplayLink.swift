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
    var resolvedSwarmCadence: ComposerStatusBarPetCadence {
        if (window as? FloatingCompanionPanel)?.isPassiveComposer == true,
           !isDraggingPet, !isPointerInsidePet, hoveredSwarmMemberName == nil { return .lowPower }
        if isDraggingPet || isPointerInsidePet || mouseDownLocalPoint != nil || hoveredSwarmMemberName != nil { return .high }
        if swarmState.boat.isVisible {
            let boat = swarmState.boat
            // 巡航时水面、船舷和船员均需重新光栅化。只在转场与跳跃时提高帧率。
            if boat.transitionPhase == .entering || boat.transitionPhase == .exiting || boat.isJumpingGap { return .high }
            if config?.swarmDemoDirectorEnabled == true { return .standard }
            return .lowPower
        }
        if window is FloatingCompanionPanel, config?.swarmDemoDirectorEnabled != true,
           petState.canHoldQuietLoop, swarmState.guests.isEmpty, swarmState.broadcastWaves.isEmpty,
           swarmState.projectiles.isEmpty { return .lowPower }
        let hostCadence = petState.preferredCadence
        if !swarmState.projectiles.isEmpty || !swarmState.broadcastWaves.isEmpty { return .high }
        let guestHigh = swarmState.guests.contains {
            $0.isEmergingFromRoof || abs($0.spawnDropOffsetY) > 0.01 || $0.isExiting || $0.state.preferredCadence == .high
        }
        if hostCadence == .high || guestHigh {
            if petState.pose == .run, !guestHigh, petState.activeShot == nil, !petState.isJumpingGap,
               config?.swarmDemoDirectorEnabled != true { return .standard }
            return .high
        }
        if hostCadence == .standard || swarmState.guests.contains(where: { $0.state.preferredCadence == .standard }) {
            return .standard
        }
        return .lowPower
    }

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
        scheduleFrames(for: target)
        renderCurrentFrame()
    }

    func stopTimer() {
        leaveIdleHold()
        ambientTimer?.invalidate()
        ambientTimer = nil
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
        currentCadence = nil
    }

    func handleDisplayLinkTick(_ link: CADisplayLink) {
        stepRoofFrame(fallbackDt: max(link.targetTimestamp - link.timestamp, 1.0 / 60.0))
    }

    private func stepRoofFrame(fallbackDt: Double) {
        guard let config, config.isPetEnabled, isEffectivelyVisible, !OverlayPerformance.shared.roofPaused else {
            stopTimer()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let rawDt = now - lastTickUptime
        // 系统帧率提示不保证实际回调频率。低帧率按小步长补齐模拟时间，每轮只合成一次。
        let fps: Double = currentCadence == .lowPower ? 10 : (currentCadence == .standard ? 24 : 60)
        guard rawDt <= 0 || rawDt >= 0.9 / fps else { return }
        let dt = rawDt > 0 ? min(0.15, rawDt) : fallbackDt
        lastTickUptime = now

        let steps = max(1, Int(ceil(dt / 0.05)))
        for _ in 0..<steps { stepSimulation(dt: dt / Double(steps)) }
        renderCurrentFrame()

        if holdQuietLoopIfNeeded(config) || parkIdlePoseIfNeeded(config) { return }
        scheduleFrames(for: resolvedSwarmCadence)
    }

    private func scheduleFrames(for cadence: ComposerStatusBarPetCadence) {
        if currentCadence == cadence { return }
        if cadence == .lowPower {
            stopTimer()
            currentCadence = cadence
            lastTickUptime = ProcessInfo.processInfo.systemUptime
            ambientTimer = OverlayRestPolicy.ambientTimer(for: self) { view in
                view.stepRoofFrame(fallbackDt: OverlayRestPolicy.ambientInterval)
            }
            return
        }
        if let displayLink {
            applyFrameRateRange(for: cadence, to: displayLink)
            return
        }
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
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 24, preferred: 24)
        case .lowPower:
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 12, preferred: 10)
        }
    }
}
