import AgyPulseCore
import AppKit
import CoreGraphics

/// 屋顶萌宠渲染调度器（统一采用 3D 精致立体体积画风 + 缩略图生成）
@MainActor
enum ComposerStatusBarPetRenderer {
    static let rgbSpace = NativeBitmapContextFactory.sRGBSpace

    struct RenderRequest {
        var drawsBallSeparately = false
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
        let colorSpace: CGColorSpace?
        let aobaiPullMode: AobaiSleighPullMode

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
            petScale: CGFloat = 1.0,
            colorSpace: CGColorSpace? = nil,
            aobaiPullMode: AobaiSleighPullMode = .defaultMode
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
            self.colorSpace = colorSpace
            self.aobaiPullMode = aobaiPullMode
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
        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: size, scale: request.scale, colorSpace: request.colorSpace
        ) else {
            return nil
        }

        let palette = resolvePalette(for: request)
        let metrics = resolveMetrics(for: request)
        let state = request.state
        let ps = request.petScale

        ctx.saveGState()
        if ps != 1.0 {
            ctx.translateBy(x: state.x * (1.0 - ps), y: request.roofY * (1.0 - ps))
            ctx.scaleBy(x: ps, y: ps)
        }
        drawPetGroundShadow(in: ctx, request: request)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: -CGFloat(state.drawerBounceOffsetY))
        drawGroundSurfaceParticles(in: ctx, request: request)
        drawBasketballHoopWorld(in: ctx, request: request)
        drawActiveTreat(in: ctx, request: request)

        ctx.saveGState()
        ctx.translateBy(x: state.x, y: request.roofY - state.y)
        ctx.concatenate(ComposerStatusBarPetBodyTransform.affineTransform(for: state))
        applyBodyRenderStyle(in: ctx, request: request, metrics: metrics, palette: palette)
        ctx.restoreGState()

        drawFrontWorldEffects(in: ctx, request: request)
        ctx.restoreGState()
        ctx.restoreGState()
        return ctx.makeImage()
    }

    /// 仅渲染紧致宠物本体精灵纹理（单宠 76×68pt，圣诞双雪橇 118×68pt；按 scale * petScale 光栅化以保证放大零模糊）
    static func renderBodySprite(_ request: RenderRequest) -> CGImage? {
        let canvas = ComposerStatusBarPetBodyCanvas.spec(for: request.companion, customPet: request.customPet)
        guard request.companion.isEnabled || request.customPet != nil,
              let ctx = NativeBitmapContextFactory.makeFlippedContext(
                  size: canvas.size,
                  scale: request.scale * max(0.5, request.petScale),
                  colorSpace: request.colorSpace
              ) else {
            return nil
        }
        let palette = resolvePalette(for: request)
        let metrics = resolveMetrics(for: request)
        ctx.translateBy(x: canvas.footOrigin.x, y: canvas.footOrigin.y)
        applyBodyRenderStyle(in: ctx, request: request, metrics: metrics, palette: palette)
        return ctx.makeImage()
    }

    /// 渲染脚底软阴影纹理（单宠 28×8pt / 圣诞双雪橇 64×8pt，缓存后全程交由 GPU 平移与缩放）
    static func renderGroundShadow(
        isDark: Bool,
        scale: CGFloat,
        colorSpace: CGColorSpace?,
        isWideSleigh: Bool = false
    ) -> CGImage? {
        let size = ComposerStatusBarPetBodyCanvas.spec(isSleigh: isWideSleigh).groundShadowSize
        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: size, scale: scale, colorSpace: colorSpace
        ) else {
            return nil
        }
        let shadowAlpha: CGFloat = isDark ? (isWideSleigh ? 0.44 : 0.52) : (isWideSleigh ? 0.16 : 0.17)
        let shade: CGFloat = isDark ? 0 : 0.08
        let ellipseW: CGFloat = isWideSleigh ? 54.0 : 22.0
        let ellipseH: CGFloat = isWideSleigh ? 4.4 : 4.0
        ctx.setFillColor(CGColor(red: shade, green: shade, blue: isDark ? 0 : 0.14, alpha: shadowAlpha))
        ctx.fillEllipse(
            in: CGRect(
                x: (size.width - ellipseW) * 0.5,
                y: (size.height - ellipseH) * 0.5,
                width: ellipseW,
                height: ellipseH
            )
        )
        return ctx.makeImage()
    }

    /// 绘制宠物背后的世界坐标特效（水波纹、脚印、落地尘、迷你篮筐与在途零食）
    static func drawBackWorldEffects(in ctx: CGContext, request: RenderRequest) {
        drawGroundSurfaceParticles(in: ctx, request: request)
        drawBasketballHoopWorld(in: ctx, request: request)
        drawActiveTreat(in: ctx, request: request)
    }

    /// 绘制宠物前景的世界坐标特效（离手飞球、庆祝粒子、飘浮符号与状态短气泡）
    static func drawFrontWorldEffects(in ctx: CGContext, request: RenderRequest, includeSpeechBubble: Bool = true) {
        drawBasketballShotBallWorld(in: ctx, request: request)
        drawCelebrationParticles(in: ctx, request: request)
        drawFloaters(in: ctx, floaters: request.state.floaters, roofY: request.roofY, isDark: request.isDark)
        if includeSpeechBubble {
            drawSpeechBubble(in: ctx, request: request)
        }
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
        if request.customPet == nil && request.companion.isSleigh {
            drawChristmasSleigh(in: ctx, request: request)
            return
        }
        let isCustomBipedal = request.customPet?.appearance.mode == .parametric
            && request.customPet?.behavior.gaitProfile != .quadruped
            && request.customPet?.behavior.gaitProfile != .sleighGlide
        let isBuiltInSpecial = request.customPet == nil
            && (request.companion.isBipedalZombie || request.companion.isBasketballChick)
        if isBuiltInSpecial || isCustomBipedal {
            applySpecialBipedalRenderStyle(in: ctx, request: request, palette: palette)
            return
        }
        let shadowColor = request.isDark
            ? CGColor(red: 0, green: 0, blue: 0, alpha: 0.48)
            : CGColor(red: 0.18, green: 0.10, blue: 0.04, alpha: 0.18)
        ctx.setShadow(offset: CGSize(width: 0, height: 0.8), blur: 2.6, color: shadowColor)
        if state.pose == .sleep {
            drawSleepingPet(in: ctx, state: state, palette: palette)
        } else {
            drawActivePet(in: ctx, state: state, metrics: metrics, palette: palette, isCritical: request.isCritical)
        }
    }
}

private extension ComposerStatusBarPetRenderer {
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
