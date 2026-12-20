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
        guard !isRenderingSuspended else {
            stopDisplayLink()
            return
        }
        let now = CACurrentMediaTime()
        let fallbackDt = max(link.targetTimestamp - link.timestamp, 1.0 / 60.0)
        let dt = lastFrameTimestamp.map { max(1.0 / 120.0, min(now - $0, 1.0 / 20.0)) } ?? fallbackDt
        lastFrameTimestamp = now

        if let nextSnapshot = onStepFrame?(dt) {
            if nextSnapshot != lastSnapshot || nextSnapshot.activeVideoClip != .none {
                applyRenderSnapshot(nextSnapshot)
            }
            if canHoldSleepPose(nextSnapshot) {
                holdingSleepPose = true
                stopDisplayLink()
            }
        }
    }

    /// 仅在非焦点窗口闭眼安睡后停表，保留当前图层。转场、巡游和视频仍由显示时钟推进。
    func canHoldSleepPose(_ snapshot: CornerPetRenderSnapshot) -> Bool {
        isPowerSavingPassiveMode && snapshot.behaviorState == .sleeping && snapshot.eyelidClosure >= 0.98
            && snapshot.mouthYawnOpacity < 0.01 && snapshot.activeVideoClip == .none && snapshot.patrolPhase == .none
            && !isEdgeTransitionActive && !isSideDragging
    }

    func wakeFromSleepHold() {
        guard holdingSleepPose else { return }
        holdingSleepPose = false
        syncDisplayLinkState()
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil else { return }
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
            let sleepFps: Float = 30
            guard abs(currentActiveFpsHint - sleepFps) > 1 else { return }
            currentActiveFpsHint = sleepFps
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: sleepFps)
            return
        }
        let hasActiveVideoOrPartMotion = snapshot.activeVideoClip != .none
            || abs(snapshot.pawLeftLiftNormalizedY) > 0.001
            || abs(snapshot.pawRightLiftNormalizedY) > 0.001
            || abs(snapshot.earLeftTiltRadians) > 0.02
            || snapshot.eyelidClosure > 0.01
        let isPatrolling = snapshot.patrolPhase != .none
        let isDeepPassiveIdle = !isPatrolling && !hasActiveVideoOrPartMotion
            && abs(snapshot.headTiltRadians) < 0.005
            && snapshot.behaviorState == .idle
        let targetMax: Float = isDeepPassiveIdle ? 15 : 60
        guard abs(currentActiveFpsHint - targetMax) > 1 else { return }
        currentActiveFpsHint = targetMax
        let minFps: Float = targetMax <= 15 ? 10 : 20
        link.preferredFrameRateRange = CAFrameRateRange(minimum: minFps, maximum: targetMax, preferred: targetMax)
    }
}
