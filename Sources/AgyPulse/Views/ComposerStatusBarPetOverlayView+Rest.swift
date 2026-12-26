import AgyPulseCore
import AppKit

extension PetRoofCALayerView {
    /// 只允许稳定循环降频，保留拖拽、短时反馈、跳跃和转场的完整时间轴。
    var isSteadyLoop: Bool {
        guard window is FloatingCompanionPanel, config?.swarmDemoDirectorEnabled == false,
              !isDraggingPet, mouseDownLocalPoint == nil else { return false }
        // 鼓波按节拍循环，阻塞抖动会反复续期，不能因此永久阻止巡航静置。
        if swarmState.boat.isVisible {
            return swarmState.boat.transitionPhase == .cruising && !swarmState.boat.isJumpingGap
        }
        guard OverlayRestPolicy.isQuiet || (!isPointerInsidePet && hoveredSwarmMemberName == nil),
              swarmState.broadcastWaves.isEmpty, swarmState.projectiles.isEmpty else { return false }
        return petState.canHoldPassiveQuietLoop && swarmState.guests.allSatisfy {
            !$0.isEmergingFromRoof && !$0.isExiting && $0.state.canHoldPassiveQuietLoop
        }
    }

    /// 任务状态仍由遥测更新。无输入或非焦点时保留当前状态的一帧，结束短时反馈后停表。
    func holdQuietLoopIfNeeded(_ config: PetOverlayConfig) -> Bool {
        guard let panel = window as? FloatingCompanionPanel, isSteadyLoop,
              panel.isPassiveComposer || OverlayRestPolicy.isQuiet
                || (config.activityState == .idle && petState.pose == .sleep && !swarmState.boat.isVisible)
        else { return false }
        stopTimer()
        if !panel.isPassiveComposer && (petState.pose != .sleep || swarmState.boat.isVisible) {
            quietHold = true
            OverlayRestPolicy.watchForInput()
        }
        return true
    }

    /// 单宠坐定后只唤醒下一次眨眼或伸懒腰。群体、投篮、睡眠飘字等仍需连续更新。
    func parkIdlePoseIfNeeded(_ config: PetOverlayConfig) -> Bool {
        guard window is FloatingCompanionPanel, !config.swarmDemoDirectorEnabled,
              config.activityState == .idle, !config.isSwarmActive, !hasActiveSwarmRenderables,
              !isDraggingPet, !isPointerInsidePet, mouseDownLocalPoint == nil,
              let delay = petState.staticHoldDuration(sleepDelay: config.customPet?.behavior.sleepDelaySec) else {
            return false
        }
        stopTimer()
        parkedSince = ProcessInfo.processInfo.systemUptime
        idleWake = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(15))
            guard !Task.isCancelled else { return }
            self?.updateTimerAndRenderIfNeeded()
        }
        return true
    }

    func leaveIdleHold() {
        quietHold = false
        guard let parkedSince else { return }
        idleWake?.cancel()
        idleWake = nil
        self.parkedSince = nil
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - parkedSince)
        if petState.pose == .sit {
            petState.idleTimer += min(elapsed, max(0, petState.blinkTimer))
            petState.blinkTimer = max(0, petState.blinkTimer - elapsed)
        }
    }
}

extension ComposerStatusBarPetState {
    /// 前台空闲态允许保持低功耗及静置停表的姿态（不排除 isBlinking 与 floaters，避免睡眠 Zzz 飘字和眨眼周期引发反复启停抖动）。
    var isQuietSleepOrIdleLoop: Bool {
        (pose == .sleep || pose == .sit)
            && !isJumpingGap && !drawerBounce.isActive
            && happyTimer <= 0 && hoverLookTimer <= 0 && celebrationTimer <= 0
            && turnTimer <= 0 && eatTimer <= 0 && tapComboResetTimer <= 0
            && activeShot == nil && activeTreat == nil && speechBubble == nil
            && !isInteractingPose && !isSleighLowFlying
            && celebrationParticles.isEmpty && landingDust.isEmpty && footprints.isEmpty
    }

    /// 可随宿主失焦或输入静置冻结的循环姿态。
    var canHoldPassiveQuietLoop: Bool {
        isQuietSleepOrIdleLoop || (
            (pose == .run || pose == .walk || pose == .compact || pose == .paw)
                && !isJumpingGap && !drawerBounce.isActive
                && activeShot == nil && fingerSpinTimer <= 0 && turnTimer <= 0
                && happyTimer <= 0 && celebrationTimer <= 0
                && activeTreat == nil && speechBubble == nil
        )
    }

    func staticHoldDuration(sleepDelay: Double?) -> TimeInterval? {
        guard pose == .sit, prefersLowPowerCadence, !isBlinking, abs(speedCurrent) < 0.01,
              abs(squashX - 1) < 0.001, abs(squashY - 1) < 0.001, turnTimer <= 0,
              activeShot == nil, eatTimer <= 0, tapComboResetTimer <= 0,
              gaitProfile != .dribbleBounce, !activeCompanion.isSleigh else { return nil }
        let threshold = sleepDelay.map { min(120, max(5, $0)) } ?? Self.idleToSleepThresholdSec
        let delay = min(blinkTimer, threshold - idleTimer)
        return delay >= 0.25 ? delay : nil
    }
}
