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
        guard canRenderFrames else {
            clearQuietHold()
            holdingSleepPose = false
            stopDisplayLink()
            layerRig.alphaVideoPlayer.update(clip: .none, token: lastSnapshot.videoPlaybackToken, suspended: true)
            return
        }
        if !holdingSleepPose { startDisplayLinkIfNeeded() }
    }

    var canRenderFrames: Bool {
        !isRenderingSuspended && !isHiddenOrHasHiddenAncestor && !OverlayMotion.shared.suspended
            && window?.isVisible == true && window?.occlusionState.contains(.visible) == true
            && !OverlayPerformance.shared.cornerPaused
    }

    func stepFrame(link: CADisplayLink) {
        advanceFrame(fallbackDt: max(link.targetTimestamp - link.timestamp, 1.0 / 60.0))
    }

    private func advanceFrame(fallbackDt: Double) {
        guard canRenderFrames else {
            stopDisplayLink()
            return
        }
        let now = CACurrentMediaTime()
        let dt = lastFrameTimestamp.map { max(1.0 / 120.0, min(now - $0, 0.15)) } ?? fallbackDt
        lastFrameTimestamp = now

        if let nextSnapshot = onStepFrame?(dt) {
            if needsLayerUpdate(nextSnapshot) {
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

    private func needsLayerUpdate(_ next: CornerPetRenderSnapshot) -> Bool {
        if next.activeVideoClip != .none { return true }
        if next == lastSnapshot { return false }
        guard !isEdgeTransitionActive, !isSideDragging, next.patrolPhase == .none,
              next.behaviorState == .idle || next.behaviorState == .tracking else { return true }
        let pixels = max(bounds.width, bounds.height) * (window?.backingScaleFactor ?? 2)
        return !Self.matchesRenderedPose(next, previous: lastSnapshot, pixels: pixels)
    }

    /// 每拍照常解算。仅合并微小的呼吸与视线变化，始终与最后上屏帧比较，避免慢动作被累计吞掉。
    static func matchesRenderedPose(_ next: CornerPetRenderSnapshot, previous: CornerPetRenderSnapshot, pixels: CGFloat) -> Bool {
        guard pixels > 0 else { return false }
        let delta = abs(next.breathingScaleX - previous.breathingScaleX)
            + abs(next.breathingScaleY - previous.breathingScaleY)
            + abs(next.headTiltRadians - previous.headTiltRadians)
            + hypot(next.headLookOffsetNormalized.x - previous.headLookOffsetNormalized.x,
                    next.headLookOffsetNormalized.y - previous.headLookOffsetNormalized.y)
        guard delta * pixels < 0.25 else { return false }
        var pose = next
        pose.breathingScaleX = previous.breathingScaleX
        pose.breathingScaleY = previous.breathingScaleY
        pose.headTiltRadians = previous.headTiltRadians
        pose.headLookOffsetNormalized = previous.headLookOffsetNormalized
        return pose == previous
    }

    /// 仅在非焦点窗口闭眼安睡后停表，保留当前图层。转场、巡游和视频仍由显示时钟推进。
    func canHoldSleepPose(_ snapshot: CornerPetRenderSnapshot) -> Bool {
        isPowerSavingPassiveMode && snapshot.behaviorState == .sleeping && snapshot.eyelidClosure >= 0.98
            && snapshot.mouthYawnOpacity < 0.01 && snapshot.activeVideoClip == .none && snapshot.patrolPhase == .none
            && !isEdgeTransitionActive && !isSideDragging
    }

    func promoteToDisplayLinkForInteractionIfNeeded() {
        guard ambientTimer != nil, !holdingSleepPose, canRenderFrames else { return }
        stopDisplayLink()
        startDisplayLinkIfNeeded()
    }

    private func syncAmbientTimer(_ snapshot: CornerPetRenderSnapshot) {
        let needsVSync = snapshot.activeVideoClip != .none
            || snapshot.patrolPhase != .none
            || isSideDragging
            || isEdgeTransitionActive
            || snapshot.behaviorState == .petted
            || snapshot.behaviorState == .celebrating
            || window?.frame.insetBy(dx: -80, dy: -80).contains(NSEvent.mouseLocation) == true
        guard window is FloatingCompanionPanel, !needsVSync else {
            if ambientTimer != nil {
                stopDisplayLink()
                syncDisplayLinkState()
            }
            return
        }
        let useLowPower = isPowerSavingPassiveMode
            || snapshot.behaviorState == .idle
            || snapshot.behaviorState == .tracking
            || snapshot.behaviorState == .sleeping
        let targetInterval = useLowPower ? OverlayRestPolicy.ambientInterval : 0.0625
        if let timer = ambientTimer, abs(timer.timeInterval - targetInterval) < 0.001 {
            return
        }
        stopDisplayLink()
        lastFrameTimestamp = CACurrentMediaTime()
        if useLowPower {
            ambientTimer = OverlayRestPolicy.ambientTimer(for: self) { view in
                view.advanceFrame(fallbackDt: OverlayRestPolicy.ambientInterval)
            }
        } else {
            let timer = OverlayRestPolicy.frameTimer(interval: targetInterval) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                MainActor.assumeIsolated { self.advanceFrame(fallbackDt: targetInterval) }
            }
            timer.tolerance = 0.008
            RunLoop.main.add(timer, forMode: .common)
            ambientTimer = timer
        }
    }

    func canHoldQuietPose(_ snapshot: CornerPetRenderSnapshot) -> Bool {
        let stable = snapshot.behaviorState == .tracking || snapshot.behaviorState == .idle
            || snapshot.behaviorState == .alert || snapshot.behaviorState == .hunting
            || (snapshot.behaviorState == .sleeping && snapshot.eyelidClosure >= 0.98)
        return stable && (snapshot.eyelidClosure < 0.01 || snapshot.behaviorState == .sleeping)
            && snapshot.mouthYawnOpacity < 0.01 && snapshot.activeVideoClip == .none && snapshot.patrolPhase == .none
            && !isEdgeTransitionActive && !isSideDragging
    }

    private func beginQuietHold(_ snapshot: CornerPetRenderSnapshot) -> Bool {
        guard window is FloatingCompanionPanel, canHoldQuietPose(snapshot) else { return false }
        if isPowerSavingPassiveMode { return true }
        guard OverlayRestPolicy.isQuiet || snapshot.behaviorState == .sleeping
            || CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved) >= 2 else { return false }
        quietSince = CACurrentMediaTime()
        if OverlayRestPolicy.isQuiet { OverlayRestPolicy.watchForInput() }
        if snapshot.behaviorState != .sleeping, let delay = remainingIdleTime?(), delay > 0 {
            quietWake = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay))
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
