import AgyPulseCore
import AppKit

extension PetRoofCALayerView {
    /// 后台单宠坐定后只唤醒下一次眨眼或伸懒腰。群体、投篮、睡眠飘字等仍需连续更新。
    func parkIdlePoseIfNeeded(_ config: PetOverlayConfig) -> Bool {
        guard (window as? FloatingCompanionPanel)?.isPassiveComposer == true,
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
