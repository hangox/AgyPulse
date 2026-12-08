import AgyPulseCore
import AppKit
import AVFoundation
import QuartzCore

/// 窗口右上角萌宠 24fps HEVC with Alpha 透明视频硬件播放控制器
///
/// - 闲时（`clip == .none`）及后台挂起态（`suspended == true`）立即 `pause()` 并隐藏图层，确保闲时 0 解码功耗
/// - `.trotLoop` 使用 `AVQueuePlayer + AVPlayerLooper` 无缝循环；`.greetWave` / `.yawnToSleep` 单次播放停在尾帧
@MainActor
final class CornerPetAlphaVideoPlayer {
    let hostLayer = CALayer()
    private let playerLayer = AVPlayerLayer()
    private var clipURLs: [CornerPetActiveVideoClip: URL] = [:]

    private var queuePlayer: AVQueuePlayer?
    private var playerLooper: AVPlayerLooper?
    private var oneShotPlayer: AVPlayer?

    private var activeClip: CornerPetActiveVideoClip = .none
    private var lastToken: Int = -1
    private var isSuspended: Bool = false
    private var isCurrentClipReadyForDisplay: Bool = false
    private var lastLayoutFrame: CGRect = .zero
    private var readinessObservation: NSKeyValueObservation?
    var onDisplayReadinessChanged: (() -> Void)?

    var isDisplayingActiveClip: Bool {
        !isSuspended && activeClip != .none && isCurrentClipReadyForDisplay && playerLayer.isReadyForDisplay
    }

    init() {
        hostLayer.masksToBounds = false
        hostLayer.backgroundColor = NSColor.clear.cgColor
        hostLayer.isHidden = true
        hostLayer.opacity = 0

        playerLayer.backgroundColor = NSColor.clear.cgColor
        playerLayer.isOpaque = false
        playerLayer.videoGravity = .resizeAspect
        hostLayer.addSublayer(playerLayer)

        readinessObservation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            let isReady = layer.isReadyForDisplay
            Task { @MainActor [weak self] in
                self?.handleDisplayReadinessChange(isReady)
            }
        }
    }

    func configure(clipURLs: [CornerPetActiveVideoClip: URL]) {
        tearDownPlayers()
        self.clipURLs = clipURLs
        activeClip = .none
        lastToken = -1
        isCurrentClipReadyForDisplay = false
        lastLayoutFrame = .zero
        hideHostLayer()
    }

    func hasClip(_ clip: CornerPetActiveVideoClip) -> Bool {
        clip != .none && clipURLs[clip] != nil
    }

    func layout(baseSpriteFrame: CGRect, videoScaleMultiplier: Double) {
        let scale = CGFloat(max(1.0, videoScaleMultiplier))
        let width = (baseSpriteFrame.width * scale).rounded()
        let height = (baseSpriteFrame.height * scale).rounded()
        let x = (baseSpriteFrame.midX - width * 0.5).rounded()
        let y = (baseSpriteFrame.midY - height * 0.5).rounded()
        let frame = CGRect(x: x, y: y, width: width, height: height)
        guard frame != lastLayoutFrame else { return }
        lastLayoutFrame = frame
        hostLayer.frame = frame
        playerLayer.frame = hostLayer.bounds
    }

    func update(clip: CornerPetActiveVideoClip, token: Int, suspended: Bool) {
        isSuspended = suspended
        if suspended || clip == .none || clipURLs[clip] == nil {
            pauseAll()
            activeClip = .none
            isCurrentClipReadyForDisplay = false
            hideHostLayer()
            return
        }

        let needsReload = activeClip != clip || lastToken != token
        activeClip = clip
        lastToken = token
        if needsReload, let url = clipURLs[clip] {
            startPlayback(clip: clip, url: url)
        } else {
            resumeActivePlayer(for: clip)
        }
        syncHostLayerVisibility()
    }

    func tearDown() {
        readinessObservation?.invalidate()
        readinessObservation = nil
        onDisplayReadinessChanged = nil
        tearDownPlayers()
        clipURLs.removeAll()
        activeClip = .none
        lastToken = -1
        isCurrentClipReadyForDisplay = false
        lastLayoutFrame = .zero
        hideHostLayer()
    }

    private func startPlayback(clip: CornerPetActiveVideoClip, url: URL) {
        pauseAll()
        isCurrentClipReadyForDisplay = false
        hideHostLayer()
        if clip == .trotLoop {
            let item = AVPlayerItem(url: url)
            let queue = AVQueuePlayer()
            queue.actionAtItemEnd = .none
            queue.isMuted = true
            let looper = AVPlayerLooper(player: queue, templateItem: item)
            queuePlayer = queue
            playerLooper = looper
            playerLayer.player = queue
            queue.play()
        } else {
            let item = AVPlayerItem(url: url)
            let player = AVPlayer(playerItem: item)
            player.actionAtItemEnd = .pause
            player.isMuted = true
            oneShotPlayer = player
            playerLayer.player = player
            player.play()
        }
    }

    private func handleDisplayReadinessChange(_ isReady: Bool) {
        let shouldShow = !isSuspended && activeClip != .none && isReady
        guard isCurrentClipReadyForDisplay != shouldShow else {
            syncHostLayerVisibility()
            return
        }
        isCurrentClipReadyForDisplay = shouldShow
        syncHostLayerVisibility()
        onDisplayReadinessChanged?()
    }

    private func syncHostLayerVisibility() {
        let shouldShow = !isSuspended && activeClip != .none && (isCurrentClipReadyForDisplay || playerLayer.isReadyForDisplay)
        if shouldShow {
            isCurrentClipReadyForDisplay = true
            hostLayer.isHidden = false
            hostLayer.opacity = 1
        } else {
            hideHostLayer()
        }
    }

    private func resumeActivePlayer(for clip: CornerPetActiveVideoClip) {
        if clip == .trotLoop {
            if queuePlayer?.timeControlStatus != .playing {
                queuePlayer?.play()
            }
        } else if let player = oneShotPlayer, player.timeControlStatus != .playing {
            let duration = player.currentItem?.duration ?? .zero
            let current = player.currentTime()
            if duration.isNumeric && current < duration - CMTime(seconds: 0.05, preferredTimescale: 600) {
                player.play()
            }
        }
    }

    private func pauseAll() {
        queuePlayer?.pause()
        oneShotPlayer?.pause()
    }

    private func tearDownPlayers() {
        pauseAll()
        playerLooper?.disableLooping()
        playerLooper = nil
        queuePlayer?.removeAllItems()
        queuePlayer = nil
        oneShotPlayer = nil
        playerLayer.player = nil
    }

    private func hideHostLayer() {
        hostLayer.isHidden = true
        hostLayer.opacity = 0
    }
}
