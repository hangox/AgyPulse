import AgyPulseCore
import AppKit
import QuartzCore

/// 隔离 CADisplayLink 回调目标，避免强引用环并保持 @MainActor 隔离
@MainActor
private final class CornerPetDisplayLinkProxy: NSObject {
    weak var stageView: CornerPetStageView?

    init(stageView: CornerPetStageView) {
        self.stageView = stageView
        super.init()
    }

    @objc func handleDisplayLink(_ link: CADisplayLink) {
        guard let stageView else {
            link.invalidate()
            return
        }
        stageView.stepFrame(link: link)
    }
}

// MARK: - CADisplayLink 调度与动态帧率省电控制

extension CornerPetStageView {
    /// 控制非聚焦可见窗口的低频深静置省电态（开启后强制压低 DisplayLink 帧率至 8fps 上限）
    public func setPowerSavingPassiveMode(_ passive: Bool) {
        guard isPowerSavingPassiveMode != passive else { return }
        isPowerSavingPassiveMode = passive
        if !passive { wakeFromSleepHold() }
        updatePreferredFrameRateIfNeeded(for: lastSnapshot)
    }

    /// 根据窗口可见性、遮挡态与息屏状态启停渲染定时器
    public func syncDisplayLinkState() {
        if holdingSleepPose { return }
        if OverlayPerformance.shared.cornerPaused {
            stopDisplayLink()
            layerRig.alphaVideoPlayer.update(clip: .none, token: lastSnapshot.videoPlaybackToken, suspended: true)
            return
        }
        let shouldRun = !isRenderingSuspended && window != nil && (window?.isVisible ?? false)
        if shouldRun {
            startDisplayLinkIfNeeded()
        } else {
            stopDisplayLink()
        }
    }

    func stepFrame(link: CADisplayLink) {
        advanceFrame(fallbackDt: max(link.targetTimestamp - link.timestamp, 1.0 / 60.0))
    }

    private func advanceFrame(fallbackDt: Double) {
        guard !isRenderingSuspended, window?.isVisible == true, !OverlayPerformance.shared.cornerPaused else {
            stopDisplayLink()
            return
        }
        let now = CACurrentMediaTime()
        let dt = lastFrameTimestamp.map { max(1.0 / 120.0, min(now - $0, 0.15)) } ?? fallbackDt
        lastFrameTimestamp = now

        if let nextSnapshot = onStepFrame?(dt) {
            if nextSnapshot != lastSnapshot || nextSnapshot.activeVideoClip != .none {
                applyRenderSnapshot(nextSnapshot)
            }
            if canHoldSleepPose(nextSnapshot) || beginQuietHold(nextSnapshot) {
                holdingSleepPose = true
                stopDisplayLink()
            } else {
                syncAmbientTimer(nextSnapshot)
            }
        }
    }

    /// 仅在非焦点窗口闭眼安睡后停表，保留当前图层。转场、巡游和视频仍由显示时钟推进。
    func canHoldSleepPose(_ snapshot: CornerPetRenderSnapshot) -> Bool {
        isPowerSavingPassiveMode && snapshot.behaviorState == .sleeping && snapshot.eyelidClosure >= 0.98
            && snapshot.mouthYawnOpacity < 0.01 && snapshot.activeVideoClip == .none && snapshot.patrolPhase == .none
            && !isEdgeTransitionActive && !isSideDragging
    }

    private func syncAmbientTimer(_ snapshot: CornerPetRenderSnapshot) {
        let canThrottle = !isPowerSavingPassiveMode && window is FloatingCompanionPanel
            && (snapshot.behaviorState == .idle || snapshot.behaviorState == .tracking || snapshot.behaviorState == .sleeping)
            && snapshot.activeVideoClip == .none && snapshot.patrolPhase == .none && !isSideDragging && !isEdgeTransitionActive
            && window?.frame.insetBy(dx: -80, dy: -80).contains(NSEvent.mouseLocation) == false
        guard canThrottle != (ambientTimer != nil) else { return }
        stopDisplayLink()
        if canThrottle {
            lastFrameTimestamp = CACurrentMediaTime()
            ambientTimer = OverlayRestPolicy.ambientTimer(for: self) { view in
                view.advanceFrame(fallbackDt: OverlayRestPolicy.ambientInterval)
            }
        } else {
            syncDisplayLinkState()
        }
    }

    func canHoldQuietPose(_ snapshot: CornerPetRenderSnapshot) -> Bool {
        let stable = snapshot.behaviorState == .tracking || snapshot.behaviorState == .idle
            || (snapshot.behaviorState == .sleeping && snapshot.eyelidClosure >= 0.98)
        return stable && (snapshot.eyelidClosure < 0.01 || snapshot.behaviorState == .sleeping)
            && snapshot.mouthYawnOpacity < 0.01 && snapshot.activeVideoClip == .none && snapshot.patrolPhase == .none
            && !isEdgeTransitionActive && !isSideDragging
    }

    private func beginQuietHold(_ snapshot: CornerPetRenderSnapshot) -> Bool {
        guard window is FloatingCompanionPanel, OverlayRestPolicy.isQuiet, canHoldQuietPose(snapshot) else { return false }
        quietSince = CACurrentMediaTime()
        OverlayRestPolicy.watchForInput()
        if snapshot.behaviorState != .sleeping {
            quietWake = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { self?.wakeFromSleepHold() }
            }
        }
        return true
    }

    func clearQuietHold() {
        quietWake?.cancel()
        quietWake = nil
        if let quietSince { onQuietElapsed?(max(0, CACurrentMediaTime() - quietSince)) }
        quietSince = nil
    }

    func wakeFromSleepHold() {
        guard holdingSleepPose else { return }
        clearQuietHold()
        holdingSleepPose = false
        syncDisplayLinkState()
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil, ambientTimer == nil else { return }
        let proxy = CornerPetDisplayLinkProxy(stageView: self)
        let link = self.displayLink(
            target: proxy,
            selector: #selector(CornerPetDisplayLinkProxy.handleDisplayLink(_:))
        )
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 60)
        lastFrameTimestamp = CACurrentMediaTime()
        link.add(to: .main, forMode: .common)
        displayLinkProxy = proxy
        displayLink = link
        currentActiveFpsHint = 60
        updatePreferredFrameRateIfNeeded(for: lastSnapshot)
    }

    func stopDisplayLink() {
        ambientTimer?.invalidate()
        ambientTimer = nil
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
        lastFrameTimestamp = nil
    }

    func updatePreferredFrameRateIfNeeded(for snapshot: CornerPetRenderSnapshot) {
        guard let link = displayLink else { return }
        if isEdgeTransitionActive {
            let transitionFps: Float = 60
            guard abs(currentActiveFpsHint - transitionFps) > 1 else { return }
            currentActiveFpsHint = transitionFps
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: transitionFps, preferred: transitionFps)
            return
        }
        if isPowerSavingPassiveMode && snapshot.behaviorState != .petted && snapshot.patrolPhase == .none {
            let passiveFps: Float = 8
            guard abs(currentActiveFpsHint - passiveFps) > 1 else { return }
            currentActiveFpsHint = passiveFps
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 5, maximum: 10, preferred: passiveFps)
            return
        }
        if snapshot.behaviorState == .sleeping {
            let sleepFps: Float = 10
            guard abs(currentActiveFpsHint - sleepFps) > 1 else { return }
            currentActiveFpsHint = sleepFps
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: sleepFps, preferred: sleepFps)
            return
        }
        let interactive = snapshot.activeVideoClip != .none || isSideDragging || snapshot.patrolPhase != .none
            || snapshot.behaviorState == .petted || snapshot.behaviorState == .celebrating
        let targetMax: Float = interactive ? 60 : (snapshot.behaviorState == .idle ? 12 : 20)
        guard abs(currentActiveFpsHint - targetMax) > 1 else { return }
        currentActiveFpsHint = targetMax
        let minFps: Float = targetMax <= 15 ? 10 : 20
        link.preferredFrameRateRange = CAFrameRateRange(minimum: minFps, maximum: targetMax, preferred: targetMax)
    }
}
