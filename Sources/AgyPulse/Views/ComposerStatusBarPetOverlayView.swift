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
    var swarmSession: SwarmSessionSnapshot?
    var swarmPetsEnabled: Bool = false
    var swarmDemoDirectorEnabled: Bool = false
    var onInteractionEvent: ((ComposerStatusBarPetInteractionEvent) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let quantizedStreamTps = (streamTps / 10.0).rounded() * 10.0
        let config = PetOverlayConfig(
            petCompanion: petCompanion,
            customPet: customPet,
            petRenderStyle: petRenderStyle,
            celebrationStyle: celebrationStyle,
            aobaiPullMode: aobaiPullMode,
            petScale: petScale,
            activityState: activityState,
            streamTps: quantizedStreamTps,
            isDarkBackdrop: isDarkBackdrop,
            isCriticalContext: isCriticalContext,
            splitGap: splitGap,
            reduceMotion: reduceMotion,
            roofHeight: roofHeight,
            reactionToken: reactionToken,
            isDrawerExpanded: isDrawerExpanded,
            sessionSwitchToken: sessionSwitchToken,
            conversationId: conversationId,
            swarmSession: swarmSession,
            swarmPetsEnabled: swarmPetsEnabled,
            swarmDemoDirectorEnabled: swarmDemoDirectorEnabled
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
    var streamTps: Double
    let isDarkBackdrop: Bool
    let isCriticalContext: Bool
    let splitGap: ComposerStatusBarSplitGap?
    let reduceMotion: Bool
    let roofHeight: CGFloat
    let reactionToken: Int
    let isDrawerExpanded: Bool
    let sessionSwitchToken: Int
    let conversationId: String
    let swarmSession: SwarmSessionSnapshot?
    let swarmPetsEnabled: Bool
    let swarmDemoDirectorEnabled: Bool

    var isPetEnabled: Bool {
        petCompanion.isEnabled || customPet != nil
    }

    var isSwarmActive: Bool {
        isPetEnabled && (swarmDemoDirectorEnabled || (swarmPetsEnabled && swarmSession != nil))
    }
}

private struct PetRoofHostView: NSViewRepresentable {
    let config: PetOverlayConfig
    let petBeamSync: ComposerStatusBarPetBeamSync?
    let interactionBridge: ComposerStatusBarPetInteractionBridge?
    let onInteractionEvent: ((ComposerStatusBarPetInteractionEvent) -> Void)?

    func makeNSView(context: Context) -> PetRoofCALayerView {
        let view = PetRoofCALayerView(frame: .zero)
        updateNSView(view, context: context)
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
    let boatLayers = SwarmBoatLayers()
    let stageContainerLayer = CALayer()
    let backEffectsLayer = PetWorldEffectsLayer()
    let swarmGuestClipLayer = CALayer()
    let bodyLayer = CALayer()
    let frontEffectsLayer = PetWorldEffectsLayer()
    let speechBubbleLayer = CALayer()
    let swarmOverflowBadgeLayer = CALayer()
    let bodyCache = PetBodySpriteCache()
    let groundShadowCache = PetGroundShadowCache()
    let speechBubbleCache = PetSpeechBubbleCache()
    let bodyPresentation = PetBodyPresentation()
    var windowObservers: [NSObjectProtocol] = []
    var lastWindowVisibility: Bool?
    var config: PetOverlayConfig?
    var petState = ComposerStatusBarPetState(initialX: 120)
    private var lastReactionToken = 0
    private var lastDrawerExpanded: Bool?
    var idleWake: Task<Void, Never>?
    var quietHold = false
    var parkedSince: TimeInterval?
    var ambientTimer: Timer?
    var displayLink: CADisplayLink?
    var displayLinkProxy: AnyObject?
    var currentCadence: ComposerStatusBarPetCadence?
    var lastTickUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var lastLayoutSize: CGSize = .zero
    private var lastBeamSyncCenterX: CGFloat?
    private var lastBeamSyncAlpha: Float?
    var lastHitSurfaceReportUptime: TimeInterval = 0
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
    var swarmState = ComposerStatusBarPetSwarmState()
    var swarmDemoDirector = ComposerStatusBarPetSwarmDemoDirector()
    var swarmGuestLayers: [String: SwarmGuestLayerPair] = [:]
    var hoveredSwarmMemberName: String?
    var wasSwarmDemoEnabled = false

    override var isFlipped: Bool { true }

    var isEffectivelyVisible: Bool {
        guard let win = window else { return false }
        return !isHiddenOrHasHiddenAncestor && !OverlayMotion.shared.suspended
            && win.isVisible && win.occlusionState.contains(.visible)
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
        OverlayPerformance.shared.roofs.add(self)
        removeVisibilityObservers()
        if let win = window {
            installVisibilityObservers(for: win)
            petBeamSync?.isExternalDriven = config?.isPetEnabled ?? false
            lastTickUptime = ProcessInfo.processInfo.systemUptime
            updateTimerAndRenderIfNeeded()
        } else {
            stopHiddenRoof()
            petBeamSync?.isExternalDriven = false
            interactionBridge?.resetHitSurface()
        }
    }

    override func viewDidHide() { super.viewDidHide(); stopHiddenRoof() }
    override func viewDidUnhide() { super.viewDidUnhide(); updateTimerAndRenderIfNeeded() }

    override func layout() {
        super.layout()
        guard abs(bounds.width - lastLayoutSize.width) > 0.5 || abs(bounds.height - lastLayoutSize.height) > 0.5 else {
            return
        }
        lastLayoutSize = bounds.size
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
        // 吞吐量只参与下一次模拟，不改变静帧，也不应唤醒已停下的时钟。
        config?.streamTps = next.streamTps
        if config == next { return }
        leaveIdleHold()
        let prev = config
        let wasEnabled = prev?.isPetEnabled ?? false
        config = next
        petBeamSync?.isExternalDriven = next.isPetEnabled

        if next.reactionToken != lastReactionToken {
            lastReactionToken = next.reactionToken
            if next.isPetEnabled { petState.triggerHappyReaction() }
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
        syncDrawerBounceForConfig(wasEnabled: wasEnabled, next: next)

        guard next.isPetEnabled else {
            stopTimer()
            clearAllCompositeLayers()
            interactionBridge?.resetHitSurface()
            return
        }
        syncSwarmStateForConfig(previous: prev, next: next)
        updateTimerAndRenderIfNeeded()
    }

    private func syncDrawerBounceForConfig(wasEnabled: Bool, next: PetOverlayConfig) {
        if let prevExpanded = lastDrawerExpanded {
            if prevExpanded != next.isDrawerExpanded {
                lastDrawerExpanded = next.isDrawerExpanded
                if wasEnabled && next.isPetEnabled {
                    petState.triggerDrawerBounce(isExpanding: next.isDrawerExpanded, reduceMotion: next.reduceMotion)
                }
            }
        } else {
            lastDrawerExpanded = next.isDrawerExpanded
        }
    }

    private func syncSwarmStateForConfig(previous prev: PetOverlayConfig?, next: PetOverlayConfig) {
        if !next.swarmDemoDirectorEnabled && wasSwarmDemoEnabled {
            handleDemoDisabled(next: next)
            return
        }
        if !next.swarmPetsEnabled && !next.swarmDemoDirectorEnabled {
            handleSwarmPetsDisabled(previous: prev, next: next)
            return
        }
        if next.swarmDemoDirectorEnabled && !wasSwarmDemoEnabled {
            stepSimulation(dt: 0.06)
        } else if prev?.conversationId != next.conversationId,
                  next.swarmSession == nil,
                  hasActiveSwarmRenderables,
                  !swarmState.belongsToActiveBoat(conversationId: next.conversationId),
                  !swarmState.boat.isForcedExit {
            clearAllSwarmLayers()
            swarmState.observeSoloSession(conversationId: next.conversationId, dt: 0)
        } else {
            if next.swarmSession == nil, !hasActiveSwarmRenderables, prev == nil || prev?.conversationId != next.conversationId {
                swarmState.observeSoloSession(conversationId: next.conversationId, dt: 0)
            }
            stepImmediateSwarmTransitionIfNeeded(
                next: next,
                prevSwarmEnabled: prev?.swarmPetsEnabled,
                prevSwarmCoordId: prev?.swarmSession?.coordinatorConversationId,
                prevSwarmNil: prev?.swarmSession == nil,
                prevConvId: prev?.conversationId
            )
        }
    }

    private func handleDemoDisabled(next: PetOverlayConfig) {
        wasSwarmDemoEnabled = false
        hoveredSwarmMemberName = nil
        let hasRealSwarm = next.swarmPetsEnabled && ComposerStatusBarPetSwarmState.shouldShowTeamVehicle(for: next.swarmSession)
        if hasRealSwarm {
            swarmDemoDirector.reset(initialHostX: petState.x)
        } else if !next.reduceMotion && swarmState.boat.isVisible && bounds.width > 40 {
            triggerImmediateBoatExit()
        } else {
            clearAllSwarmLayers()
        }
    }

    private func handleSwarmPetsDisabled(previous prev: PetOverlayConfig?, next: PetOverlayConfig) {
        if !next.reduceMotion && swarmState.boat.isVisible && prev?.swarmPetsEnabled == true && bounds.width > 40 {
            triggerImmediateBoatExit()
            return
        }
        let needsReset = hasActiveSwarmRenderables
            || prev?.swarmPetsEnabled == true
            || swarmState.trackedCoordinatorConversationId != nil
            || hoveredSwarmMemberName != nil
        if needsReset {
            clearAllSwarmLayers()
            if prev?.swarmPetsEnabled == true && bounds.width > 40 {
                lastTickUptime = ProcessInfo.processInfo.systemUptime
                stepSimulation(dt: 0.016)
            }
        }
    }

    private func triggerImmediateBoatExit() {
        swarmState.requestBoatExit(reduceMotion: false, barWidth: Double(bounds.width), hostState: &petState)
        lastTickUptime = ProcessInfo.processInfo.systemUptime
        stepSimulation(dt: 0.016)
    }

    private func stepImmediateSwarmTransitionIfNeeded(
        next: PetOverlayConfig,
        prevSwarmEnabled: Bool?,
        prevSwarmCoordId: String?,
        prevSwarmNil: Bool,
        prevConvId: String?
    ) {
        guard !next.reduceMotion, !next.swarmDemoDirectorEnabled, next.swarmPetsEnabled else {
            return
        }
        let swarmChanged = prevSwarmEnabled != next.swarmPetsEnabled
            || prevSwarmCoordId != next.swarmSession?.coordinatorConversationId
            || prevSwarmNil != (next.swarmSession == nil)
            || prevConvId != next.conversationId
        guard swarmChanged, bounds.width > 40 else {
            return
        }
        // 切入/切出 Swarm 同帧立即推进 16ms 激活客宠钻出/钻回并拉起 60fps 定时器，消除 10fps 起步僵直
        lastTickUptime = ProcessInfo.processInfo.systemUptime
        stepSimulation(dt: 0.016)
    }
}

extension PetRoofCALayerView {
    func stepSimulation(dt: Double, syncBeam: Bool = true) {
        guard let config, bounds.width > 40 else { return }
        stepSwarmOrSingleSimulation(dt: dt, config: config)
        guard syncBeam else { return }

        let beamX = swarmState.boat.isVisible
            ? CGFloat(swarmState.boat.centerX)
            : CGFloat(petState.syncedBeamCenterX(for: config.activityState))
        let beamAlpha = Float(petState.syncedBeamAlphaMultiplier(for: config.activityState))
        let movedEnough = lastBeamSyncCenterX.map { abs($0 - beamX) >= 0.5 } ?? true
        let alphaChanged = lastBeamSyncAlpha.map { abs($0 - beamAlpha) >= 0.02 } ?? true
        if movedEnough || alphaChanged {
            lastBeamSyncCenterX = beamX
            lastBeamSyncAlpha = beamAlpha
            petBeamSync?.update(centerX: beamX, alpha: beamAlpha)
        }
    }
}
