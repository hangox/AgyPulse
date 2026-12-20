import AgyPulseCore
import AppKit
import QuartzCore

/// 单个 Swarm 客宠复用的双层 CALayer（地面阴影挂根层，本体挂 stageContainerLayer 与主宠/特效同框弹跳）
@MainActor
final class SwarmGuestLayerPair {
    let groundShadowLayer = CALayer()
    let bodyLayer = CALayer()
    var lastBodyKey: PetBodySpriteCacheKey?

    init() {
        groundShadowLayer.bounds = CGRect(origin: .zero, size: ComposerStatusBarPetBodyCanvas.groundShadowSize)
        groundShadowLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        groundShadowLayer.isHidden = true
        bodyLayer.bounds = CGRect(origin: .zero, size: ComposerStatusBarPetBodyCanvas.size)
        bodyLayer.anchorPoint = ComposerStatusBarPetBodyCanvas.anchorPoint
        bodyLayer.isHidden = true
    }

    func removeFromSuperlayers() {
        groundShadowLayer.removeFromSuperlayer()
        bodyLayer.removeFromSuperlayer()
    }
}

/// 屋顶 Swarm 多宠编队步进、共享缓存 CALayer 池复用、60fps 调度与鼠标悬停名牌扩展
extension PetRoofCALayerView {
    var hasActiveSwarmRenderables: Bool {
        swarmState.boat.isVisible
            || !swarmState.guests.isEmpty
            || !swarmState.projectiles.isEmpty
            || !swarmState.broadcastWaves.isEmpty
            || swarmState.overflowCount > 0
    }

    var resolvedSwarmCadence: ComposerStatusBarPetCadence {
        if (window as? FloatingCompanionPanel)?.isPassiveComposer == true,
           !isDraggingPet, !isPointerInsidePet, hoveredSwarmMemberName == nil { return .lowPower }
        if swarmState.boat.isVisible {
            let boat = swarmState.boat
            let needsHigh = boat.transitionPhase == .entering || boat.transitionPhase == .exiting
                || !boat.activeSweeps.isEmpty || !boat.ripples.isEmpty || !boat.drumWaves.isEmpty
                || boat.isJumpingGap || boat.shakeTimer > 0
                || boat.seats.contains { $0.activity == .working || $0.popBounce > 0.02 }
            return needsHigh ? .high : .standard
        }
        let hostCadence = petState.preferredCadence
        if !swarmState.projectiles.isEmpty || !swarmState.broadcastWaves.isEmpty { return .high }
        let guestHigh = swarmState.guests.contains {
            $0.isEmergingFromRoof || abs($0.spawnDropOffsetY) > 0.01 || $0.isExiting || $0.state.preferredCadence == .high
        }
        if hostCadence == .high || guestHigh { return .high }
        if hostCadence == .standard || swarmState.guests.contains(where: { $0.state.preferredCadence == .standard }) {
            return .standard
        }
        return .lowPower
    }

    func stepSwarmOrSingleSimulation(dt: Double, config: PetOverlayConfig) {
        if config.swarmDemoDirectorEnabled {
            stepDemoDirectorSimulation(dt: dt, config: config)
            return
        }
        wasSwarmDemoEnabled = false
        if !swarmState.boat.isVisible {
            let activeSwarm = config.swarmPetsEnabled ? config.swarmSession : nil
            let hostDriver = ComposerStatusBarPetSwarmState.resolveHostDriver(
                swarm: activeSwarm,
                activeConversationId: config.conversationId,
                activeActivity: config.activityState,
                activeStreamTps: config.streamTps,
                clockSec: lastTickUptime
            )
            stepSinglePetSimulation(dt: dt, config: config, hostDriver: hostDriver)
        }

        let isFinishingBoatExit = swarmState.boat.isVisible && swarmState.boat.transitionPhase == .exiting
        let shouldStepSwarm = (config.swarmPetsEnabled && (config.swarmSession != nil || hasActiveSwarmRenderables))
            || isFinishingBoatExit
        if shouldStepSwarm {
            let swarmInput = ComposerStatusBarPetSwarmStepInput(
                dt: dt, barWidth: Double(bounds.width), splitGap: config.splitGap, reduceMotion: config.reduceMotion,
                swarm: config.swarmPetsEnabled ? config.swarmSession : nil, petScale: Double(config.petScale),
                activeConversationId: config.conversationId,
                activeConversationActivity: config.activityState, activeConversationStreamTps: config.streamTps
            )
            swarmState.step(swarmInput, hostState: &petState)
            if !config.swarmPetsEnabled && !swarmState.boat.isVisible && hasActiveSwarmRenderables {
                clearAllSwarmLayers()
            }
        } else if hasActiveSwarmRenderables {
            clearAllSwarmLayers()
        } else if config.swarmPetsEnabled {
            swarmState.observeSoloSession(conversationId: config.conversationId, dt: dt)
        }
    }

    private func stepSinglePetSimulation(
        dt: Double,
        config: PetOverlayConfig,
        hostDriver: SwarmHostDriverResolution
    ) {
        let input = ComposerStatusBarPetStepInput(
            dt: dt,
            barWidth: Double(bounds.width),
            activityState: hostDriver.activityState,
            streamTps: hostDriver.streamTps,
            splitGap: config.splitGap,
            isCriticalContext: hostDriver.isViewingCoordinator ? config.isCriticalContext : false,
            reduceMotion: config.reduceMotion,
            sessionSwitchToken: config.sessionSwitchToken,
            conversationId: hostDriver.conversationId,
            celebrationStyle: hostDriver.isViewingCoordinator ? config.celebrationStyle : .off,
            customPet: config.customPet,
            companion: config.petCompanion,
            petScale: Double(config.petScale),
            aobaiPullMode: config.aobaiPullMode
        )
        petState.step(input)
    }

    private func stepDemoDirectorSimulation(dt: Double, config: PetOverlayConfig) {
        if !wasSwarmDemoEnabled {
            swarmDemoDirector.reset(initialHostX: petState.x)
            wasSwarmDemoEnabled = true
        }
        syncHostInteractionIntoDemoIfNeeded()
        swarmDemoDirector.step(
            dt: dt,
            barWidth: Double(bounds.width),
            hostCompanion: config.petCompanion,
            reduceMotion: config.reduceMotion
        )
        petState = swarmDemoDirector.hostState
        petState.activeCustomPet = config.customPet
        petState.aobaiPullMode = config.aobaiPullMode
        petState.gaitProfile = config.customPet?.behavior.gaitProfile ?? config.petCompanion.defaultGaitProfile
        swarmState = swarmDemoDirector.swarmState

        applyDemoSplitGapAndScaleCompatibility(dt: dt, config: config)
    }

    private func syncHostInteractionIntoDemoIfNeeded() {
        let shouldPreserveHost = isDraggingPet
            || petState.pose.isInteractivePose
            || petState.drawerBounce.isActive
            || petState.celebrationTimer > 0
            || petState.activeTreat != nil
            || petState.happyTimer > 0
        if shouldPreserveHost {
            swarmDemoDirector.hostState = petState
        }
    }

    private func applyDemoSplitGapAndScaleCompatibility(dt: Double, config: PetOverlayConfig) {
        let width = Double(bounds.width)
        let ps = Double(config.petScale)
        if let gap = config.splitGap, !config.reduceMotion {
            let gapMin = Double(gap.gapMinXInBar) - 6.0
            let gapMax = Double(gap.gapMaxXInBar) + 6.0
            if !petState.isJumpingGap && petState.x >= gapMin && petState.x <= gapMax {
                let stepIn = ComposerStatusBarPetStepInput(
                    dt: min(0.016, dt), barWidth: width, activityState: .streaming,
                    streamTps: 60.0, splitGap: gap, reduceMotion: false,
                    customPet: config.customPet, companion: config.petCompanion,
                    petScale: ps, aobaiPullMode: config.aobaiPullMode
                )
                petState.step(stepIn)
                swarmDemoDirector.hostState = petState
            }
            for idx in swarmState.guests.indices where !swarmState.guests[idx].isExiting {
                let gx = swarmState.guests[idx].state.x
                if !swarmState.guests[idx].state.isJumpingGap && gx >= gapMin && gx <= gapMax {
                    let gCompanion = swarmState.guests[idx].companion
                    let gIn = ComposerStatusBarPetStepInput(
                        dt: min(0.016, dt), barWidth: width, activityState: .streaming,
                        streamTps: 48.0, splitGap: gap, reduceMotion: false,
                        companion: gCompanion, petScale: ps
                    )
                    swarmState.guests[idx].state.step(gIn)
                }
            }
            swarmDemoDirector.swarmState = swarmState
        }
        let safeHalf = ComposerStatusBarPetBodyCanvas.horizontalSafeHalfWidth(
            companion: config.petCompanion,
            customPet: config.customPet,
            petScale: ps
        )
        let minX = min(width * 0.5 - 4.0, safeHalf + 4.0)
        let maxX = max(minX + 4.0, width - safeHalf - 4.0)
        petState.x = min(maxX, max(minX, petState.x))
    }

    func renderSwarmGuestLayers(config: PetOverlayConfig, scale: CGFloat, colorSpace: CGColorSpace) {
        if swarmState.boat.isVisible {
            for pair in swarmGuestLayers.values {
                pair.groundShadowLayer.isHidden = true
                pair.bodyLayer.isHidden = true
            }
            return
        }
        if swarmState.guests.isEmpty && swarmGuestLayers.isEmpty { return }
        let activeNames = Set(swarmState.guests.map(\.memberName))
        let staleNames = swarmGuestLayers.keys.filter { !activeNames.contains($0) }
        for name in staleNames {
            swarmGuestLayers.removeValue(forKey: name)?.removeFromSuperlayers()
        }
        guard !swarmState.guests.isEmpty else { return }

        backEffectsLayer.zPosition = 2
        bodyLayer.zPosition = 20
        frontEffectsLayer.zPosition = 50
        for (index, guest) in swarmState.guests.enumerated() {
            let pair = ensureGuestLayerPair(for: guest.memberName)
            pair.bodyLayer.zPosition = Double(index) * 0.1
            updateGuestShadowLayer(pair.groundShadowLayer, guest: guest, config: config, scale: scale, colorSpace: colorSpace)
            updateGuestBodyLayer(pair, guest: guest, config: config, scale: scale, colorSpace: colorSpace)
        }
    }

    private func ensureGuestLayerPair(for memberName: String) -> SwarmGuestLayerPair {
        if let existing = swarmGuestLayers[memberName] {
            return existing
        }
        let pair = SwarmGuestLayerPair()
        layer?.insertSublayer(pair.groundShadowLayer, below: stageContainerLayer)
        swarmGuestClipLayer.addSublayer(pair.bodyLayer)
        swarmGuestLayers[memberName] = pair
        return pair
    }

    private func updateGuestShadowLayer(
        _ shadowLayer: CALayer,
        guest: SwarmPetMemberRuntime,
        config: PetOverlayConfig,
        scale: CGFloat,
        colorSpace: CGColorSpace
    ) {
        let isOverSplitGap = config.splitGap.map {
            guest.state.x >= Double($0.gapMinXInBar) - 4.0 && guest.state.x <= Double($0.gapMaxXInBar) + 4.0
        } ?? false
        let emergeVisibility = guest.roofEmergenceVisibility
        if isOverSplitGap || guest.alpha <= 0.01 || emergeVisibility <= 0.02 {
            shadowLayer.isHidden = true
            return
        }
        let ps = max(0.5, config.petScale)
        let airFactor = CGFloat(max(0.35, 1.0 - max(0.0, guest.totalElevationY) / 26.0))
        shadowLayer.isHidden = false
        shadowLayer.opacity = Float(guest.alpha * emergeVisibility)
        shadowLayer.applyImageIfChanged(groundShadowCache.image(
            isDark: config.isDarkBackdrop, scale: scale * ps, colorSpace: colorSpace, isWideSleigh: false
        ))
        shadowLayer.applyGeometry(
            position: CGPoint(x: guest.state.x, y: config.roofHeight + 0.5),
            transform: CATransform3DMakeScale(airFactor * ps, airFactor * ps, 1.0), scale: scale * ps
        )
    }

    private func updateGuestBodyLayer(
        _ pair: SwarmGuestLayerPair,
        guest: SwarmPetMemberRuntime,
        config: PetOverlayConfig,
        scale: CGFloat,
        colorSpace: CGColorSpace
    ) {
        let ps = max(0.5, config.petScale)
        let canvas = ComposerStatusBarPetBodyCanvas.spec(for: guest.companion, customPet: nil)
        let targetBounds = CGRect(origin: .zero, size: canvas.size)
        if pair.bodyLayer.bounds != targetBounds {
            pair.bodyLayer.bounds = targetBounds
        }
        if pair.bodyLayer.anchorPoint != canvas.anchorPoint {
            pair.bodyLayer.anchorPoint = canvas.anchorPoint
        }
        let elevation = guest.state.y + guest.spawnDropOffsetY
        pair.bodyLayer.isHidden = guest.alpha <= 0.01
        pair.bodyLayer.opacity = Float(guest.alpha)
        let transform = ComposerStatusBarPetBodyTransform.affineTransform(for: guest.state, petScale: ps)
        pair.bodyLayer.applyGeometry(
            position: CGPoint(x: guest.state.x, y: config.roofHeight - elevation * Double(ps)),
            transform: CATransform3DMakeAffineTransform(transform), scale: scale * ps
        )

        let key = PetBodySpriteCacheKey(
            companion: guest.companion,
            customPetFingerprint: "",
            renderStyle: config.petRenderStyle,
            isDark: config.isDarkBackdrop,
            isCritical: false,
            scaleQuarter: Int((scale * ps * 4.0).rounded()),
            colorSpaceName: (colorSpace.name as String?) ?? "sRGB",
            poseKey: ComposerStatusBarPetBodyPoseKey.make(from: guest.state)
        )
        if key == pair.lastBodyKey, pair.bodyLayer.contents != nil {
            return
        }
        let guestReq = makeGuestRenderRequest(guest: guest, config: config, scale: scale, colorSpace: colorSpace)
        pair.bodyLayer.contents = bodyCache.image(for: key) {
            ComposerStatusBarPetRenderer.renderBodySprite(guestReq)
        }
        pair.lastBodyKey = key
    }

    private func makeGuestRenderRequest(
        guest: SwarmPetMemberRuntime,
        config: PetOverlayConfig,
        scale: CGFloat,
        colorSpace: CGColorSpace
    ) -> ComposerStatusBarPetRenderer.RenderRequest {
        let activity: LiveActivityState = guest.activity == .working ? .streaming : .idle
        let semanticColor = ComposerStatusBarOpticalPalette.color(for: activity, isDark: config.isDarkBackdrop)
        return ComposerStatusBarPetRenderer.RenderRequest(
            size: bounds.size,
            roofY: config.roofHeight,
            scale: scale,
            state: guest.state,
            companion: guest.companion,
            customPet: nil,
            renderStyle: config.petRenderStyle,
            activityColor: ComposerStatusBarOpticalPalette.resolveCGColor(semanticColor),
            splitGap: config.splitGap,
            isDark: config.isDarkBackdrop,
            isCritical: false,
            petScale: config.petScale,
            colorSpace: colorSpace,
            aobaiPullMode: .defaultMode
        )
    }

    func makeSwarmRenderContext(config: PetOverlayConfig) -> ComposerStatusBarPetRenderer.SwarmWorldRenderContext {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let cs = NativeBitmapContextFactory.resolveDisplayColorSpace(for: window)
        return ComposerStatusBarPetRenderer.SwarmWorldRenderContext(
            size: bounds.size, roofY: config.roofHeight, isDark: config.isDarkBackdrop,
            petScale: config.petScale, hostState: petState, swarmState: swarmState,
            hoveredMemberName: hoveredSwarmMemberName, customPet: config.customPet,
            renderStyle: config.petRenderStyle, backingScale: scale, colorSpace: cs
        )
    }

    func clearAllSwarmLayers() {
        for pair in swarmGuestLayers.values {
            pair.removeFromSuperlayers()
        }
        swarmGuestLayers.removeAll()
        swarmState = ComposerStatusBarPetSwarmState()
        hoveredSwarmMemberName = nil
        wasSwarmDemoEnabled = false
    }

    @discardableResult
    func updateSwarmHoverMember(at localPoint: CGPoint, config: PetOverlayConfig) -> Bool {
        guard config.isSwarmActive else {
            let changed = hoveredSwarmMemberName != nil
            hoveredSwarmMemberName = nil
            return changed
        }
        let ps = max(0.5, Double(config.petScale))
        var nextHovered: String?
        if swarmState.boat.isVisible {
            for seat in swarmState.boat.seats where
                swarmState.boat.memberHitRectInBar(for: seat, roofHeight: Double(config.roofHeight), petScale: ps).contains(localPoint) {
                nextHovered = seat.memberName
                break
            }
            if nextHovered != hoveredSwarmMemberName {
                hoveredSwarmMemberName = nextHovered
                return true
            }
            return false
        }
        let hostHit = petState.petHitRectInBar(roofHeight: Double(config.roofHeight), petScale: ps)
        if hostHit.contains(localPoint) {
            nextHovered = swarmState.coordinatorName
        } else {
            for guest in swarmState.guests.reversed() where !guest.isExiting && guest.alpha > 0.2 {
                let elev = guest.state.y + guest.spawnDropOffsetY
                let rect = CGRect(
                    x: guest.state.x - 21.0 * ps, y: Double(config.roofHeight) - elev * ps - 38.0 * ps + 6.0,
                    width: 42.0 * ps, height: 38.0 * ps
                )
                if rect.contains(localPoint) { nextHovered = guest.memberName; break }
            }
        }
        if nextHovered != hoveredSwarmMemberName {
            hoveredSwarmMemberName = nextHovered
            return true
        }
        return false
    }
}
