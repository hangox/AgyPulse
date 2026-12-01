import AgyPulseCore
import AppKit
import CoreGraphics

/// 屋顶萌宠渲染调度器（支持 3D 精致 Emoji / 原生 Emoji / 描边卡通 / 微像素 24×16 四套画风 + 缩略图生成）
@MainActor
enum ComposerStatusBarPetRenderer {
    static let rgbSpace = CGColorSpaceCreateDeviceRGB()

    struct RenderRequest {
        let size: CGSize
        let roofY: CGFloat
        let scale: CGFloat
        let state: ComposerStatusBarPetState
        let companion: ComposerStatusBarPetCompanion
        let customPet: CustomPetDefinition?
        let renderStyle: ComposerStatusBarPetRenderStyle
        let activityColor: CGColor
        let splitGap: ComposerStatusBarSplitGap?
        let isDark: Bool
        let isCritical: Bool
        let petScale: CGFloat

        init(
            size: CGSize,
            roofY: CGFloat,
            scale: CGFloat,
            state: ComposerStatusBarPetState,
            companion: ComposerStatusBarPetCompanion,
            customPet: CustomPetDefinition? = nil,
            renderStyle: ComposerStatusBarPetRenderStyle = .emoji3d,
            activityColor: CGColor,
            splitGap: ComposerStatusBarSplitGap? = nil,
            isDark: Bool,
            isCritical: Bool,
            petScale: CGFloat = 1.0
        ) {
            self.size = size
            self.roofY = roofY
            self.scale = scale
            self.state = state
            self.companion = companion
            self.customPet = customPet
            self.renderStyle = renderStyle
            self.activityColor = activityColor
            self.splitGap = splitGap
            self.isDark = isDark
            self.isCritical = isCritical
            self.petScale = petScale
        }
    }

    struct HeadPoseState {
        let blinking: Bool
        let happy: Bool
        let tongue: Bool
        let sleep: Bool
        let earTilt: Double
    }

    static func render(_ request: RenderRequest) -> CGImage? {
        let size = request.size
        guard request.companion.isEnabled || request.customPet != nil, size.width > 4, size.height > 4 else {
            return nil
        }
        let pxW = max(1, Int((size.width * request.scale).rounded()))
        let pxH = max(1, Int((size.height * request.scale).rounded()))
        guard let ctx = CGContext(
            data: nil, width: pxW, height: pxH, bitsPerComponent: 8, bytesPerRow: 0,
            space: rgbSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: request.scale, y: -request.scale)

        let palette = request.customPet.map { PetEmoji3DPalette.resolve(for: $0) }
            ?? PetEmoji3DPalette.resolve(for: request.companion)
        let metrics = request.customPet?.effectiveMetrics
            ?? ComposerStatusBarPetBodyMetrics.metrics(for: request.companion)
        let state = request.state
        let ps = request.petScale

        ctx.saveGState()
        if ps != 1.0 {
            ctx.translateBy(x: state.x * (1.0 - ps), y: request.roofY * (1.0 - ps))
            ctx.scaleBy(x: ps, y: ps)
        }
        drawGroundEffects(in: ctx, request: request)
        drawActiveTreat(in: ctx, request: request)

        ctx.saveGState()
        ctx.translateBy(x: state.x, y: request.roofY - state.y)
        let turnScale = state.turnTimer > 0 ? max(0.35, 1.0 - state.turnTimer * 4.0) : 1.0
        ctx.scaleBy(x: state.direction * state.squashX * turnScale, y: state.squashY)
        let bodyTilt = state.flipAngle + (state.pose == .dragged ? state.dragSwing * 0.16 : 0)
        if abs(bodyTilt) > 0.001 {
            ctx.translateBy(x: 0, y: -10.0)
            ctx.rotate(by: bodyTilt)
            ctx.translateBy(x: 0, y: 10.0)
        }
        applyBodyRenderStyle(in: ctx, request: request, metrics: metrics, palette: palette)
        ctx.restoreGState()

        drawCelebrationParticles(in: ctx, request: request)
        drawFloaters(in: ctx, floaters: state.floaters, roofY: request.roofY, isDark: request.isDark)
        drawSpeechBubble(in: ctx, request: request)
        ctx.restoreGState()
        return ctx.makeImage()
    }

    /// 为设置页图文选择器渲染指定自定义宠物的高清静态缩略图
    static func renderThumbnail(
        customPet: CustomPetDefinition,
        renderStyle: ComposerStatusBarPetRenderStyle,
        isDark: Bool,
        size: CGSize,
        scale: CGFloat
    ) -> NSImage? {
        renderSampleThumbnail(ThumbnailSpec(
            companion: customPet.species == .dog ? .husky : .orangeCat,
            customPet: customPet,
            renderStyle: renderStyle,
            isDark: isDark,
            size: size,
            scale: scale
        ))
    }

    /// 为设置页图文选择器渲染指定内置宠物与画风的高清静态缩略图
    static func renderThumbnail(
        companion: ComposerStatusBarPetCompanion,
        renderStyle: ComposerStatusBarPetRenderStyle,
        isDark: Bool,
        size: CGSize,
        scale: CGFloat
    ) -> NSImage? {
        guard companion.isEnabled else { return nil }
        return renderSampleThumbnail(ThumbnailSpec(
            companion: companion,
            customPet: nil,
            renderStyle: renderStyle,
            isDark: isDark,
            size: size,
            scale: scale
        ))
    }

    private struct ThumbnailSpec {
        let companion: ComposerStatusBarPetCompanion
        let customPet: CustomPetDefinition?
        let renderStyle: ComposerStatusBarPetRenderStyle
        let isDark: Bool
        let size: CGSize
        let scale: CGFloat
    }

    private static func renderSampleThumbnail(_ spec: ThumbnailSpec) -> NSImage? {
        var sampleState = ComposerStatusBarPetState(initialX: spec.size.width * 0.5)
        sampleState.pose = .run
        sampleState.gaitPhase = 0.55
        sampleState.direction = 1
        let cgColor = SemanticTokens.accentSpec.color(isDark: spec.isDark)
        let activityCG = ComposerStatusBarOpticalPalette.resolveCGColor(cgColor)
        let request = RenderRequest(
            size: spec.size,
            roofY: spec.size.height * 0.78,
            scale: spec.scale,
            state: sampleState,
            companion: spec.companion,
            customPet: spec.customPet,
            renderStyle: spec.renderStyle,
            activityColor: activityCG,
            isDark: spec.isDark,
            isCritical: false,
            petScale: 1.55
        )
        guard let cgImage = render(request) else { return nil }
        return NSImage(cgImage: cgImage, size: spec.size)
    }

    private static func applyBodyRenderStyle(
        in ctx: CGContext,
        request: RenderRequest,
        metrics: ComposerStatusBarPetBodyMetrics,
        palette: PetEmoji3DPalette
    ) {
        let state = request.state
        if let customPet = request.customPet {
            switch customPet.appearance.mode {
            case .emoji:
                drawNativeEmojiPet(
                    in: ctx, state: state, companion: request.companion, glyphOverride: customPet.appearance.emoji
                )
                return
            case .pixelMatrix:
                drawCustomPixelMatrix(
                    in: ctx, state: state, spec: customPet.appearance.pixelMatrix, isDark: request.isDark
                )
                return
            case .parametric:
                break
            }
        }
        let isCustomBipedal = request.customPet?.appearance.mode == .parametric
            && request.customPet?.behavior.gaitProfile != .quadruped
        if (request.customPet == nil && request.companion.isBipedalZombie) || isCustomBipedal {
            applyBipedalZombieRenderStyle(in: ctx, request: request, palette: palette)
            return
        }
        switch request.renderStyle {
        case .emoji3d:
            let shadowColor = request.isDark
                ? CGColor(red: 0, green: 0, blue: 0, alpha: 0.48)
                : CGColor(red: 0.18, green: 0.10, blue: 0.04, alpha: 0.18)
            ctx.setShadow(offset: CGSize(width: 0, height: 0.8), blur: 2.6, color: shadowColor)
            if state.pose == .sleep {
                drawSleepingPet(in: ctx, state: state, palette: palette)
            } else {
                drawActivePet(in: ctx, state: state, metrics: metrics, palette: palette, isCritical: request.isCritical)
            }
        case .nativeEmoji:
            let glyph = request.customPet.map { $0.species == .dog ? "🐕" : ($0.species == .cat ? "🐈" : $0.appearance.emoji) }
            drawNativeEmojiPet(in: ctx, state: state, companion: request.companion, glyphOverride: glyph)
        case .cartoon:
            drawCartoonPet(in: ctx, request: request, metrics: metrics, palette: palette)
        case .pixel:
            drawPixelPet(in: ctx, state: state, palette: palette, isDark: request.isDark)
        }
    }

    private static func applyBipedalZombieRenderStyle(
        in ctx: CGContext,
        request: RenderRequest,
        palette: PetEmoji3DPalette
    ) {
        switch request.renderStyle {
        case .emoji3d:
            let shadowColor = request.isDark
                ? CGColor(red: 0, green: 0, blue: 0, alpha: 0.48)
                : CGColor(red: 0.18, green: 0.10, blue: 0.04, alpha: 0.18)
            ctx.setShadow(offset: CGSize(width: 0, height: 0.8), blur: 2.6, color: shadowColor)
            drawBipedalZombie(in: ctx, request: request, palette: palette, isCartoon: false)
        case .nativeEmoji:
            drawNativeEmojiPet(in: ctx, state: request.state, companion: request.companion)
        case .cartoon:
            drawBipedalZombie(in: ctx, request: request, palette: palette, isCartoon: true)
        case .pixel:
            let zombieKind: ComposerStatusBarPetCompanion = (
                request.companion == .westernZombie || request.customPet?.behavior.gaitProfile == .zombieShuffle
            ) ? .westernZombie : .chineseZombie
            drawZombiePixelPet(
                in: ctx, state: request.state, companion: zombieKind,
                palette: palette, isDark: request.isDark
            )
        }
    }
}

private extension ComposerStatusBarPetRenderer {
    static func drawGroundEffects(in ctx: CGContext, request: RenderRequest) {
        let state = request.state
        let roofY = request.roofY
        let activityColor = request.activityColor
        let splitGap = request.splitGap
        let isDark = request.isDark
        for ripple in state.ripples {
            let alpha = CGFloat((ripple.life / max(0.01, ripple.maxLife)) * 0.65)
            ctx.saveGState()
            ctx.setStrokeColor(activityColor.copy(alpha: alpha) ?? activityColor)
            ctx.setLineWidth(1.2)
            let ry = max(1.2, ripple.radius * 0.22)
            ctx.strokeEllipse(in: CGRect(
                x: ripple.x - ripple.radius, y: roofY + 1.0 - ry,
                width: ripple.radius * 2.0, height: ry * 2.0
            ))
            ctx.restoreGState()
        }

        for fp in state.footprints {
            let alpha = CGFloat((fp.life / max(0.01, fp.maxLife)) * 0.55)
            ctx.saveGState()
            ctx.setFillColor(activityColor.copy(alpha: alpha) ?? activityColor)
            ctx.fillEllipse(in: CGRect(x: fp.x - 2.2, y: roofY + 0.6, width: 4.4, height: 1.8))
            ctx.restoreGState()
        }

        let isOverSplitGap = splitGap.map {
            state.x >= Double($0.gapMinXInBar) - 4.0 && state.x <= Double($0.gapMaxXInBar) + 4.0
        } ?? false
        if !isOverSplitGap {
            let airFactor = max(0.35, 1.0 - state.y / 26.0)
            ctx.saveGState()
            let shadowAlpha: CGFloat = isDark ? 0.52 : 0.17
            let shade: CGFloat = isDark ? 0 : 0.08
            ctx.setFillColor(CGColor(red: shade, green: shade, blue: isDark ? 0 : 0.14, alpha: shadowAlpha))
            let rx = 11.0 * airFactor
            let ry = 2.0 * airFactor
            ctx.fillEllipse(in: CGRect(x: state.x - rx, y: roofY + 0.5 - ry, width: rx * 2.0, height: ry * 2.0))
            ctx.restoreGState()
        }

        for dust in state.landingDust {
            let alpha = CGFloat(dust.life / max(0.01, dust.maxLife))
            ctx.saveGState()
            let base = isDark
                ? CGColor(red: 0.82, green: 0.88, blue: 0.97, alpha: alpha * 0.55)
                : CGColor(red: 0.58, green: 0.64, blue: 0.72, alpha: alpha * 0.65)
            ctx.setFillColor(base)
            let r = dust.radius
            ctx.fillEllipse(in: CGRect(x: dust.x - r, y: roofY - dust.y - r, width: r * 2.0, height: r * 2.0))
            ctx.restoreGState()
        }
    }

    static func drawSleepingPet(
        in ctx: CGContext,
        state: ComposerStatusBarPetState,
        palette: PetEmoji3DPalette
    ) {
        let breath = sin(state.gaitPhase) * 0.45
        drawTail(in: ctx, palette: palette, phase: state.gaitPhase * 0.5, origin: CGPoint(x: -10.5, y: -3.5), isSleep: true)

        ctx.saveGState()
        let oval = CGRect(x: -13.6, y: -10.8 - breath * 1.3, width: 25.2, height: (5.8 + breath) * 2.0)
        let path = CGPath(ellipseIn: oval, transform: nil)
        fillRadialGradient(
            in: ctx, path: path,
            geom: RadialGradientGeom(
                start: CGPoint(x: -2, y: -8.5 - breath * 0.4), startRadius: 1.5,
                end: CGPoint(x: 0, y: -5), endRadius: 14
            ),
            stops: [(0, palette.light), (0.55, palette.mid), (1, palette.dark)]
        )
        if palette.companion == .orangeCat || palette.companion == .calicoCat {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            drawSoftStripes(in: ctx, color: palette.marking, origin: CGPoint(x: -4, y: -9.8 - breath * 0.3))
            ctx.restoreGState()
        }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.translateBy(x: 7.2, y: -5.6 - breath * 0.4)
        let sleepHead = HeadPoseState(blinking: true, happy: false, tongue: false, sleep: true, earTilt: 0.12)
        drawHead(in: ctx, palette: palette, headState: sleepHead)
        ctx.restoreGState()
    }

    static func drawActivePet(
        in ctx: CGContext,
        state: ComposerStatusBarPetState,
        metrics: ComposerStatusBarPetBodyMetrics,
        palette: PetEmoji3DPalette,
        isCritical: Bool
    ) {
        let k = state.evaluateKinematics(metrics: metrics, isCritical: isCritical)
        let hip = CGPoint(x: -metrics.bodyLen * 0.30, y: k.bodyY + 2.2 - k.bodyPitch * 4.0)
        let shoulder = CGPoint(x: metrics.bodyLen * 0.28, y: k.bodyY + 2.2 + k.bodyPitch * 4.0)
        let isRagdoll = palette.companion == .ragdollCat

        drawLegPair(
            in: ctx, palette: palette,
            pair: LegPairSpec(
                hip: CGPoint(x: hip.x - 1.4, y: hip.y), shoulder: CGPoint(x: shoulder.x - 1.4, y: shoulder.y),
                backAngle: k.backLegB, frontAngle: k.frontLegB, len: metrics.legLen, isBack: true, isRagdoll: isRagdoll
            )
        )

        let tailSpeed = (state.happyTimer > 0 || state.pose == .run || state.pose == .paw)
            ? state.gaitPhase * 1.4 : state.gaitPhase * 0.65
        drawTail(
            in: ctx, palette: palette, phase: tailSpeed,
            origin: CGPoint(x: hip.x - 3.2, y: k.bodyY - 1.2 - k.bodyPitch * 5.0), isSleep: false
        )

        drawTorso(in: ctx, metrics: metrics, palette: palette, bodyY: k.bodyY, bodyPitch: k.bodyPitch)

        drawLegPair(
            in: ctx, palette: palette,
            pair: LegPairSpec(
                hip: hip, shoulder: shoulder, backAngle: k.backLegA, frontAngle: k.frontLegA,
                len: metrics.legLen, isBack: false, isRagdoll: isRagdoll
            )
        )

        ctx.saveGState()
        let headBob = state.happyTimer > 0 ? sin(state.gaitPhase * 1.2) * 1.1 : 0
        let headNod = (state.pose == .sit && !palette.isCat) ? sin(state.gaitPhase * 0.5) * 0.08 : 0
        ctx.translateBy(x: k.headX, y: k.headY + headBob)
        ctx.rotate(by: headNod)
        let headPose = HeadPoseState(
            blinking: state.isBlinking, happy: state.happyTimer > 0,
            tongue: state.pose == .run && !palette.isCat, sleep: false, earTilt: k.earTilt
        )
        drawHead(in: ctx, palette: palette, headState: headPose)
        ctx.restoreGState()
    }
}
