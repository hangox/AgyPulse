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
    var isUnpressedBoatCruise: Bool {
        let boat = swarmState.boat
        return boat.isVisible && boat.transitionPhase == .cruising && !boat.isJumpingGap
            && !isDraggingPet && mouseDownLocalPoint == nil
    }

    var resolvedSwarmCadence: ComposerStatusBarPetCadence {
        if (window as? FloatingCompanionPanel)?.isPassiveComposer == true,
           !isDraggingPet, !isPointerInsidePet, hoveredSwarmMemberName == nil { return .lowPower }
        if isUnpressedBoatCruise { return .lowPower }
        if isDraggingPet || isPointerInsidePet || mouseDownLocalPoint != nil || hoveredSwarmMemberName != nil { return .high }
        if swarmState.boat.isVisible {
            let boat = swarmState.boat
            // 转场、跳跃保持同步刷新，常规巡航和击鼓共用 8 帧时钟。
            if boat.transitionPhase == .entering || boat.transitionPhase == .exiting
                || boat.isJumpingGap || !boat.drumWaves.isEmpty || boat.shakeTimer > 0 { return .high }
            return .standard
        }
        if config?.swarmDemoDirectorEnabled != true,
           (config?.activityState ?? .idle) == .idle,
           petState.isQuietSleepOrIdleLoop,
           swarmState.guests.isEmpty,
           swarmState.broadcastWaves.isEmpty,
           swarmState.projectiles.isEmpty {
            return .lowPower
        }
        let hostCadence = petState.preferredCadence
        if !swarmState.projectiles.isEmpty || !swarmState.broadcastWaves.isEmpty { return .high }
        let guestHigh = swarmState.guests.contains {
            $0.isEmergingFromRoof || abs($0.spawnDropOffsetY) > 0.01 || $0.isExiting || $0.state.preferredCadence == .high
        }
        if hostCadence == .high || guestHigh {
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
            if isEffectivelyVisible { stopTimer() } else { stopHiddenRoof() }
            return
        }
        if config.reduceMotion {
            stopTimer()
            stepSimulation(dt: 0.016)
            renderCurrentFrame()
            return
        }
        // 遥测改变姿态时只提交新的静帧。若模拟触发跳跃等短时动作，继续调度直到动作结束。
        if let panel = window as? FloatingCompanionPanel,
           panel.isPassiveComposer || OverlayRestPolicy.isQuiet, isSteadyLoop {
            stepSimulation(dt: 0.016)
            renderCurrentFrame()
            if holdQuietLoopIfNeeded(config) { return }
        } else {
            renderCurrentFrame()
        }
        scheduleFrames(for: resolvedSwarmCadence)
    }

    func stopHiddenRoof() {
        stopTimer()
        OverlayLayerUpdates.withoutActions { boatLayers.clear() }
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
        // 对齐 60Hz/120Hz 整除分频窗口：30fps 对应 33.3ms，60fps 对应 16.7ms。低帧率按小步长补齐模拟时间，每轮只合成一次。
        let minInterval: Double
        switch currentCadence {
        case .lowPower: minInterval = 0.09
        case .standard: minInterval = 0.027
        case .high, .none: minInterval = 0.0125
        }
        guard rawDt <= 0 || rawDt >= minInterval else { return }
        let dt = rawDt > 0 ? min(0.25, rawDt) : fallbackDt
        lastTickUptime = now

        let steps = max(1, Int(ceil(dt / 0.05)))
        // 物理模拟保留所有子步。光束只同步最终落点，与屋顶图层一起提交到同一个画面。
        for index in 1...steps { stepSimulation(dt: dt / Double(steps), syncBeam: index == steps) }
        renderCurrentFrame()

        if holdQuietLoopIfNeeded(config) || parkIdlePoseIfNeeded(config) { return }
        scheduleFrames(for: resolvedSwarmCadence)
    }

    func needsHardwareVSyncLink(for cadence: ComposerStatusBarPetCadence) -> Bool {
        guard cadence != .lowPower, !isUnpressedBoatCruise else { return false }
        if isDraggingPet || isPointerInsidePet || mouseDownLocalPoint != nil || hoveredSwarmMemberName != nil {
            return true
        }
        return swarmState.boat.isVisible && (
            swarmState.boat.transitionPhase == .entering
                || swarmState.boat.transitionPhase == .exiting
                || swarmState.boat.isJumpingGap
        )
    }

    private func scheduleVSyncLink(for cadence: ComposerStatusBarPetCadence) {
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

    private func scheduleFrames(for cadence: ComposerStatusBarPetCadence) {
        if needsHardwareVSyncLink(for: cadence) {
            scheduleVSyncLink(for: cadence)
            return
        }
        let targetInterval: TimeInterval
        let tolerance: TimeInterval
        // 非交互的持续奔跑、漫步和巡航由低频时钟驱动；拖拽和短时特效保留原始节奏。
        if isSteadyLoop && cadence != .lowPower {
            targetInterval = 1.0 / 12.0
            tolerance = 0.006
        } else {
            switch cadence {
            case .lowPower:
                targetInterval = OverlayRestPolicy.ambientInterval
                tolerance = 0.012
            case .standard:
                targetInterval = 1.0 / 30.0
                tolerance = 0.004
            case .high:
                targetInterval = 1.0 / 30.0
                tolerance = 0.002
            }
        }
        if currentCadence == cadence, displayLink == nil,
           let timer = ambientTimer, abs(timer.timeInterval - targetInterval) < 0.001 {
            return
        }
        stopTimer()
        currentCadence = cadence
        lastTickUptime = ProcessInfo.processInfo.systemUptime
        if cadence == .lowPower {
            ambientTimer = OverlayRestPolicy.ambientTimer(for: self) { view in
                view.stepRoofFrame(fallbackDt: OverlayRestPolicy.ambientInterval)
            }
        } else {
            let timer = OverlayRestPolicy.frameTimer(interval: targetInterval) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                MainActor.assumeIsolated { self.stepRoofFrame(fallbackDt: targetInterval) }
            }
            timer.tolerance = tolerance
            RunLoop.main.add(timer, forMode: .common)
            ambientTimer = timer
        }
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
