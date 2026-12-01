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
    let activityState: LiveActivityState
    let streamTps: Double
    let isDarkBackdrop: Bool
    let isCriticalContext: Bool
    let splitGap: ComposerStatusBarSplitGap?
    let roofHeight: CGFloat
    let reactionToken: Int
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
            activityState: activityState,
            streamTps: streamTps,
            isDarkBackdrop: isDarkBackdrop,
            isCriticalContext: isCriticalContext,
            splitGap: splitGap,
            reduceMotion: reduceMotion,
            roofHeight: roofHeight,
            reactionToken: reactionToken,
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
    let activityState: LiveActivityState
    let streamTps: Double
    let isDarkBackdrop: Bool
    let isCriticalContext: Bool
    let splitGap: ComposerStatusBarSplitGap?
    let reduceMotion: Bool
    let roofHeight: CGFloat
    let reactionToken: Int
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
    private let petLayer = CALayer()
    var config: PetOverlayConfig?
    var petState = ComposerStatusBarPetState(initialX: 120)
    private var lastReactionToken = 0
    private var timer: Timer?
    private var currentInterval: TimeInterval = 0
    private var lastTickUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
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

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        petLayer.anchorPoint = CGPoint(x: 0, y: 0)
        layer?.addSublayer(petLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从 Interface Builder 初始化")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopTimer()
            petBeamSync?.isExternalDriven = false
            interactionBridge?.resetHitSurface()
        } else if let config {
            petBeamSync?.isExternalDriven = config.isPetEnabled
            updateTimerAndRenderIfNeeded()
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        petLayer.frame = bounds
        CATransaction.commit()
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
            let initX = max(48.0, min(140.0, bounds.width * 0.25))
            petState = ComposerStatusBarPetState(initialX: initX)
            lastTickUptime = ProcessInfo.processInfo.systemUptime
        }

        if !next.isPetEnabled {
            stopTimer()
            petLayer.isHidden = true
            petLayer.contents = nil
            interactionBridge?.resetHitSurface()
            return
        }

        petLayer.isHidden = false
        updateTimerAndRenderIfNeeded()
    }

    func updateTimerAndRenderIfNeeded() {
        guard let config, config.isPetEnabled, window != nil else {
            stopTimer()
            return
        }
        if config.reduceMotion {
            stopTimer()
            stepSimulation(dt: 0.016)
            renderCurrentFrame()
            return
        }
        let targetInterval: TimeInterval = petState.prefersLowPowerCadence ? (1.0 / 12.0) : (1.0 / 60.0)
        if timer == nil || abs(currentInterval - targetInterval) > 0.002 {
            scheduleTimer(interval: targetInterval)
        }
        renderCurrentFrame()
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
        guard let config, config.isPetEnabled, window != nil else {
            stopTimer()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = now - lastTickUptime
        lastTickUptime = now
        stepSimulation(dt: dt)
        renderCurrentFrame()

        let desiredInterval: TimeInterval = petState.prefersLowPowerCadence ? (1.0 / 12.0) : (1.0 / 60.0)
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
            companion: config.petCompanion
        )
        petState.step(input)

        let beamX = CGFloat(petState.syncedBeamCenterX(for: config.activityState))
        let beamAlpha = Float(petState.syncedBeamAlphaMultiplier(for: config.activityState))
        petBeamSync?.update(centerX: beamX, alpha: beamAlpha)
    }

    func renderCurrentFrame() {
        guard let config, config.isPetEnabled,
              bounds.width > 4, bounds.height > 4 else {
            interactionBridge?.resetHitSurface()
            return
        }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let semanticColor = config.isCriticalContext
            ? SemanticTokens.dangerSpec.color(isDark: config.isDarkBackdrop)
            : ComposerStatusBarOpticalPalette.color(for: config.activityState, isDark: config.isDarkBackdrop)
        let activityCG = ComposerStatusBarOpticalPalette.resolveCGColor(semanticColor)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        petLayer.contentsScale = scale
        let request = ComposerStatusBarPetRenderer.RenderRequest(
            size: bounds.size,
            roofY: config.roofHeight,
            scale: scale,
            state: petState,
            companion: config.petCompanion,
            customPet: config.customPet,
            renderStyle: config.petRenderStyle,
            activityColor: activityCG,
            splitGap: config.splitGap,
            isDark: config.isDarkBackdrop,
            isCritical: config.isCriticalContext
        )
        petLayer.contents = ComposerStatusBarPetRenderer.render(request)
        CATransaction.commit()
        reportHitSurface()
    }
}
