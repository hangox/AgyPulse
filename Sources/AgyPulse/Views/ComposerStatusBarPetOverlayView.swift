import AgyPulseCore
import AppKit
import QuartzCore
import SwiftUI

/// 输入框顶部状态条屋顶萌宠叠加层（仅宠物动态热区响应鼠标摸头/喂食/拖拽，周围透明区完全穿透）
struct ComposerStatusBarPetOverlayView: View {
    let petCompanion: ComposerStatusBarPetCompanion
    var customPet: CustomPetDefinition?
    var petRenderStyle: ComposerStatusBarPetRenderStyle = .emoji3d
    var celebrationStyle: ComposerStatusBarPetCelebrationStyle = .tieredCeremony
    var aobaiPullMode: AobaiSleighPullMode = .defaultMode
    var petScale: CGFloat = 1.0
    let activityState: LiveActivityState
    let streamTps: Double
    let isDarkBackdrop: Bool
    let isCriticalContext: Bool
    let splitGap: ComposerStatusBarSplitGap?
    let roofHeight: CGFloat
    let reactionToken: Int
    var isDrawerExpanded: Bool = false
    var sessionSwitchToken: Int = 0
    var conversationId: String = ""
    var petBeamSync: ComposerStatusBarPetBeamSync?
    var interactionBridge: ComposerStatusBarPetInteractionBridge?
    var onInteractionEvent: ((ComposerStatusBarPetInteractionEvent) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let config = PetOverlayConfig(
            petCompanion: petCompanion,
            customPet: customPet,
            petRenderStyle: petRenderStyle,
            celebrationStyle: celebrationStyle,
            aobaiPullMode: aobaiPullMode,
            petScale: petScale,
            activityState: activityState,
            streamTps: streamTps,
            isDarkBackdrop: isDarkBackdrop,
            isCriticalContext: isCriticalContext,
            splitGap: splitGap,
            reduceMotion: reduceMotion,
            roofHeight: roofHeight,
            reactionToken: reactionToken,
            isDrawerExpanded: isDrawerExpanded,
            sessionSwitchToken: sessionSwitchToken,
            conversationId: conversationId
        )
        PetRoofHostView(
            config: config,
            petBeamSync: petBeamSync,
            interactionBridge: interactionBridge,
            onInteractionEvent: onInteractionEvent
        )
    }
}

struct PetOverlayConfig: Equatable {
    let petCompanion: ComposerStatusBarPetCompanion
    let customPet: CustomPetDefinition?
    let petRenderStyle: ComposerStatusBarPetRenderStyle
    let celebrationStyle: ComposerStatusBarPetCelebrationStyle
    let aobaiPullMode: AobaiSleighPullMode
    let petScale: CGFloat
    let activityState: LiveActivityState
    let streamTps: Double
    let isDarkBackdrop: Bool
    let isCriticalContext: Bool
    let splitGap: ComposerStatusBarSplitGap?
    let reduceMotion: Bool
    let roofHeight: CGFloat
    let reactionToken: Int
    let isDrawerExpanded: Bool
    let sessionSwitchToken: Int
    let conversationId: String

    var isPetEnabled: Bool {
        petCompanion.isEnabled || customPet != nil
    }
}

private struct PetRoofHostView: NSViewRepresentable {
    let config: PetOverlayConfig
    let petBeamSync: ComposerStatusBarPetBeamSync?
    let interactionBridge: ComposerStatusBarPetInteractionBridge?
    let onInteractionEvent: ((ComposerStatusBarPetInteractionEvent) -> Void)?

    func makeNSView(context: Context) -> PetRoofCALayerView {
        let view = PetRoofCALayerView(frame: .zero)
        view.attachDependencies(
            beamSync: petBeamSync,
            bridge: interactionBridge,
            onInteractionEvent: onInteractionEvent
        )
        view.applyConfig(config)
        return view
    }

    func updateNSView(_ nsView: PetRoofCALayerView, context: Context) {
        nsView.attachDependencies(
            beamSync: petBeamSync,
            bridge: interactionBridge,
            onInteractionEvent: onInteractionEvent
        )
        nsView.applyConfig(config)
    }
}

@MainActor
final class PetRoofCALayerView: NSView {
    let groundShadowLayer = CALayer()
    let backEffectsLayer = PetWorldEffectsLayer()
    let bodyLayer = CALayer()
    let frontEffectsLayer = PetWorldEffectsLayer()
    let bodyCache = PetBodySpriteCache()
    let groundShadowCache = PetGroundShadowCache()
    var lastRenderedBodyKey: PetBodySpriteCacheKey?
    var windowObservers: [NSObjectProtocol] = []
    var workspaceObservers: [NSObjectProtocol] = []

    var config: PetOverlayConfig?
    var petState = ComposerStatusBarPetState(initialX: 120)
    private var lastReactionToken = 0
    private var lastDrawerExpanded: Bool?
    private var timer: Timer?
    private var currentInterval: TimeInterval = 0
    var lastTickUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    private weak var petBeamSync: ComposerStatusBarPetBeamSync?
    weak var interactionBridge: ComposerStatusBarPetInteractionBridge?
    var onInteractionEvent: ((ComposerStatusBarPetInteractionEvent) -> Void)?
    var trackingArea: NSTrackingArea?
    var pendingSingleClickWorkItem: DispatchWorkItem?
    var mouseDownLocalPoint: CGPoint?
    var dragStartStateX: Double = 0
    var dragStartStateY: Double = 0
    var isPointerInsidePet = false
    var isDraggingPet = false
    var lastHoverCheckUptime: TimeInterval = ProcessInfo.processInfo.systemUptime

    override var isFlipped: Bool { true }

    private var isEffectivelyVisible: Bool {
        guard let win = window else { return false }
        return win.isVisible && win.occlusionState.contains(.visible)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        setupCompositeLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从 Interface Builder 初始化")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeVisibilityObservers()
        if let win = window {
            installVisibilityObservers(for: win)
            petBeamSync?.isExternalDriven = config?.isPetEnabled ?? false
            lastTickUptime = ProcessInfo.processInfo.systemUptime
            updateTimerAndRenderIfNeeded()
        } else {
            stopTimer()
            petBeamSync?.isExternalDriven = false
            interactionBridge?.resetHitSurface()
        }
    }

    override func layout() {
        super.layout()
        if config != nil {
            renderCurrentFrame()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if config != nil {
            renderCurrentFrame()
        }
    }

    func attachDependencies(
        beamSync: ComposerStatusBarPetBeamSync?,
        bridge: ComposerStatusBarPetInteractionBridge?,
        onInteractionEvent: ((ComposerStatusBarPetInteractionEvent) -> Void)?
    ) {
        self.petBeamSync = beamSync
        self.interactionBridge = bridge
        self.onInteractionEvent = onInteractionEvent
        bridge?.commandHandler = { [weak self] command in
            self?.executeCommand(command)
        }
        if let config {
            beamSync?.isExternalDriven = config.isPetEnabled
        }
    }

    func applyConfig(_ next: PetOverlayConfig) {
        let wasEnabled = config?.isPetEnabled ?? false
        let prevReaction = lastReactionToken
        config = next
        petBeamSync?.isExternalDriven = next.isPetEnabled

        if next.reactionToken != prevReaction {
            lastReactionToken = next.reactionToken
            if next.isPetEnabled {
                petState.triggerHappyReaction()
            }
        }

        if !wasEnabled && next.isPetEnabled {
            let initX = max(60.0, min(160.0, bounds.width * 0.25))
            petState = ComposerStatusBarPetState(initialX: initX)
            lastTickUptime = ProcessInfo.processInfo.systemUptime
        }
        petState.activeCompanion = next.petCompanion
        petState.activeCustomPet = next.customPet
        petState.aobaiPullMode = next.aobaiPullMode
        petState.gaitProfile = next.customPet?.behavior.gaitProfile ?? next.petCompanion.defaultGaitProfile

        if let prevExpanded = lastDrawerExpanded {
            if prevExpanded != next.isDrawerExpanded {
                lastDrawerExpanded = next.isDrawerExpanded
                if wasEnabled && next.isPetEnabled {
                    petState.triggerDrawerBounce(
                        isExpanding: next.isDrawerExpanded,
                        reduceMotion: next.reduceMotion
                    )
                }
            }
        } else {
            lastDrawerExpanded = next.isDrawerExpanded
        }

        if !next.isPetEnabled {
            stopTimer()
            clearAllCompositeLayers()
            interactionBridge?.resetHitSurface()
            return
        }

        updateTimerAndRenderIfNeeded()
    }

    func updateTimerAndRenderIfNeeded() {
        guard let config, config.isPetEnabled, isEffectivelyVisible else {
            stopTimer()
            return
        }
        if config.reduceMotion {
            stopTimer()
            stepSimulation(dt: 0.016)
            renderCurrentFrame()
            return
        }
        let target = targetInterval(for: petState.preferredCadence)
        if timer == nil || abs(currentInterval - target) > 0.002 {
            scheduleTimer(interval: target)
        }
        renderCurrentFrame()
    }

    private func targetInterval(for cadence: ComposerStatusBarPetCadence) -> TimeInterval {
        switch cadence {
        case .lowPower: return 1.0 / 10.0
        case .standard: return 1.0 / 30.0
        case .high: return 1.0 / 60.0
        }
    }

    private func scheduleTimer(interval: TimeInterval) {
        stopTimer()
        currentInterval = interval
        lastTickUptime = ProcessInfo.processInfo.systemUptime
        let scheduled = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.handleTick()
            }
        }
        RunLoop.main.add(scheduled, forMode: .common)
        timer = scheduled
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        currentInterval = 0
    }

    private func handleTick() {
        guard let config, config.isPetEnabled, isEffectivelyVisible else {
            stopTimer()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = now - lastTickUptime
        lastTickUptime = now
        stepSimulation(dt: dt)
        renderCurrentFrame()

        let desiredInterval = targetInterval(for: petState.preferredCadence)
        if abs(desiredInterval - currentInterval) > 0.002 {
            scheduleTimer(interval: desiredInterval)
        }
    }

    private func stepSimulation(dt: Double) {
        guard let config, bounds.width > 40 else { return }
        let input = ComposerStatusBarPetStepInput(
            dt: dt,
            barWidth: Double(bounds.width),
            activityState: config.activityState,
            streamTps: config.streamTps,
            splitGap: config.splitGap,
            isCriticalContext: config.isCriticalContext,
            reduceMotion: config.reduceMotion,
            sessionSwitchToken: config.sessionSwitchToken,
            conversationId: config.conversationId,
            celebrationStyle: config.celebrationStyle,
            customPet: config.customPet,
            companion: config.petCompanion,
            petScale: Double(config.petScale),
            aobaiPullMode: config.aobaiPullMode
        )
        petState.step(input)

        let beamX = CGFloat(petState.syncedBeamCenterX(for: config.activityState))
        let beamAlpha = Float(petState.syncedBeamAlphaMultiplier(for: config.activityState))
        petBeamSync?.update(centerX: beamX, alpha: beamAlpha)
    }
}
