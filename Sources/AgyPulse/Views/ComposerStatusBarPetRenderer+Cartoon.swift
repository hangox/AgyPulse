import AgyPulseCore
import CoreGraphics

/// 暖萌圆润粗描边矢量卡通全身画风渲染扩展
extension ComposerStatusBarPetRenderer {
    private struct CartoonLegSpec {
        let origin: CGPoint
        let len: Double
        let angle: Double
        let palette: PetEmoji3DPalette
        let outline: CGColor
        let isBack: Bool
    }

    private struct CartoonTailSpec {
        let palette: PetEmoji3DPalette
        let outline: CGColor
        let phase: Double
        let origin: CGPoint
        let isSleep: Bool
    }

    private struct CartoonEarSpec {
        let origin: CGPoint
        let earSize: Double
        let palette: PetEmoji3DPalette
        let outline: CGColor
        let tilt: Double
        let isBack: Bool
    }

    private struct CartoonTorsoTransform {
        let y: Double
        let pitch: Double
    }

    static func drawCartoonPet(
        in ctx: CGContext,
        request: RenderRequest,
        metrics: ComposerStatusBarPetBodyMetrics,
        palette: PetEmoji3DPalette
    ) {
        let state = request.state
        let outline = request.isDark ? palette.outlineDark : palette.outlineLight
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)

        if state.pose == .sleep {
            drawCartoonSleep(in: ctx, state: state, palette: palette, outline: outline)
            return
        }

        let k = state.evaluateKinematics(metrics: metrics, isCritical: request.isCritical)
        let hip = CGPoint(x: -metrics.bodyLen * 0.30, y: k.bodyY + 2.2 - k.bodyPitch * 4.0)
        let shoulder = CGPoint(x: metrics.bodyLen * 0.28, y: k.bodyY + 2.2 + k.bodyPitch * 4.0)

        drawCartoonLeg(in: ctx, spec: CartoonLegSpec(
            origin: CGPoint(x: hip.x - 1.5, y: hip.y),
            len: metrics.legLen, angle: k.backLegB,
            palette: palette, outline: outline, isBack: true
        ))
        drawCartoonLeg(in: ctx, spec: CartoonLegSpec(
            origin: CGPoint(x: shoulder.x - 1.5, y: shoulder.y),
            len: metrics.legLen, angle: k.frontLegB,
            palette: palette, outline: outline, isBack: true
        ))

        let tailPhase = (state.happyTimer > 0 || state.pose == .run || state.pose == .paw)
            ? state.gaitPhase * 1.4 : state.gaitPhase * 0.65
        drawCartoonTail(in: ctx, spec: CartoonTailSpec(
            palette: palette, outline: outline, phase: tailPhase,
            origin: CGPoint(x: hip.x - 3, y: k.bodyY - 1.2 - k.bodyPitch * 5), isSleep: false
        ))

        drawCartoonTorso(
            in: ctx, metrics: metrics, palette: palette, outline: outline,
            transform: CartoonTorsoTransform(y: k.bodyY, pitch: k.bodyPitch)
        )

        drawCartoonLeg(in: ctx, spec: CartoonLegSpec(
            origin: hip, len: metrics.legLen, angle: k.backLegA,
            palette: palette, outline: outline, isBack: false
        ))
        drawCartoonLeg(in: ctx, spec: CartoonLegSpec(
            origin: shoulder, len: metrics.legLen, angle: k.frontLegA,
            palette: palette, outline: outline, isBack: false
        ))

        drawCartoonActiveHead(
            in: ctx, state: state, palette: palette, metrics: metrics,
            placement: CartoonHeadPlacement(headX: k.headX, headY: k.headY, earTilt: k.earTilt, outline: outline)
        )
    }

    private struct CartoonHeadPlacement {
        let headX: Double
        let headY: Double
        let earTilt: Double
        let outline: CGColor
    }

    private static func drawCartoonActiveHead(
        in ctx: CGContext,
        state: ComposerStatusBarPetState,
        palette: PetEmoji3DPalette,
        metrics: ComposerStatusBarPetBodyMetrics,
        placement: CartoonHeadPlacement
    ) {
        ctx.saveGState()
        let headBob = state.happyTimer > 0 ? sin(state.gaitPhase * 1.2) * 1.1 : 0
        let headNod = (state.pose == .sit && !palette.isCat) ? sin(state.gaitPhase * 0.5) * 0.08 : 0
        ctx.translateBy(x: placement.headX, y: placement.headY + headBob)
        ctx.rotate(by: headNod)
        let headPose = HeadPoseState(
            blinking: state.isBlinking, happy: state.happyTimer > 0,
            tongue: state.pose == .run && !palette.isCat, sleep: false, earTilt: placement.earTilt
        )
        drawCartoonHead(in: ctx, palette: palette, outline: placement.outline, metrics: metrics, headState: headPose)
        ctx.restoreGState()
    }

    private static func drawCartoonSleep(
        in ctx: CGContext,
        state: ComposerStatusBarPetState,
        palette: PetEmoji3DPalette,
        outline: CGColor
    ) {
        let breath = sin(state.gaitPhase) * 0.45
        drawCartoonTail(in: ctx, spec: CartoonTailSpec(
            palette: palette, outline: outline,
            phase: state.gaitPhase * 0.5, origin: CGPoint(x: -10, y: -4), isSleep: true
        ))

        let bodyRect = CGRect(x: -13.5, y: -10.5 - breath * 1.3, width: 25.0, height: (5.5 + breath) * 2.0)
        ctx.setFillColor(palette.mid)
        ctx.fillEllipse(in: bodyRect)
        ctx.setStrokeColor(outline)
        ctx.setLineWidth(1.45)
        ctx.strokeEllipse(in: bodyRect)

        ctx.saveGState()
        ctx.translateBy(x: 7.5, y: -5.5 - breath * 0.4)
        let metrics = ComposerStatusBarPetBodyMetrics.metrics(for: palette.companion)
        let sleepHead = HeadPoseState(blinking: true, happy: false, tongue: false, sleep: true, earTilt: 0.1)
        drawCartoonHead(in: ctx, palette: palette, outline: outline, metrics: metrics, headState: sleepHead)
        ctx.restoreGState()
    }

    private static func drawCartoonTorso(
        in ctx: CGContext,
        metrics: ComposerStatusBarPetBodyMetrics,
        palette: PetEmoji3DPalette,
        outline: CGColor,
        transform: CartoonTorsoTransform
    ) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: transform.y)
        ctx.rotate(by: transform.pitch)

        let bodyRect = CGRect(x: -metrics.bodyLen * 0.5, y: -metrics.bodyH * 0.5, width: metrics.bodyLen, height: metrics.bodyH)
        let bodyPath = CGPath(ellipseIn: bodyRect, transform: nil)
        ctx.setFillColor(palette.mid)
        ctx.addPath(bodyPath)
        ctx.fillPath()

        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.clip()
        ctx.setFillColor(palette.bellyTop)
        ctx.fillEllipse(in: CGRect(
            x: 2 - metrics.bodyLen * 0.42, y: metrics.bodyH * 0.28 - metrics.bodyH * 0.34,
            width: metrics.bodyLen * 0.84, height: metrics.bodyH * 0.68
        ))
        if palette.companion == .corgi {
            ctx.fillEllipse(in: CGRect(x: -metrics.bodyLen * 0.42 - 5, y: 0.5 - 4.8, width: 10, height: 9.6))
        } else if palette.companion == .orangeCat {
            drawSoftStripes(in: ctx, color: palette.marking, origin: CGPoint(x: -2, y: -metrics.bodyH * 0.42))
        }
        ctx.restoreGState()

        ctx.setStrokeColor(outline)
        ctx.setLineWidth(1.45)
        ctx.strokeEllipse(in: bodyRect)

        ctx.setStrokeColor(palette.collar)
        ctx.setLineWidth(2.0)
        ctx.move(to: CGPoint(x: metrics.bodyLen * 0.24, y: -metrics.bodyH * 0.38))
        ctx.addQuadCurve(
            to: CGPoint(x: metrics.bodyLen * 0.28, y: metrics.bodyH * 0.34),
            control: CGPoint(x: metrics.bodyLen * 0.34, y: 0)
        )
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawCartoonLeg(in ctx: CGContext, spec: CartoonLegSpec) {
        ctx.saveGState()
        ctx.translateBy(x: spec.origin.x, y: spec.origin.y)
        ctx.rotate(by: spec.angle)
        let rect = CGRect(x: -2.1, y: -0.5, width: 4.2, height: spec.len + 1.2)
        let path = CGPath(roundedRect: rect, cornerWidth: 2.0, cornerHeight: 2.0, transform: nil)
        ctx.setFillColor(spec.isBack ? spec.palette.dark : spec.palette.mid)
        ctx.addPath(path)
        ctx.fillPath()

        ctx.setFillColor(spec.palette.companion == .ragdollCat ? spec.palette.marking : spec.palette.bellyTop)
        ctx.fillEllipse(in: CGRect(x: -2.0, y: spec.len - 1.2, width: 4.8, height: 3.0))
        ctx.setStrokeColor(spec.outline)
        ctx.setLineWidth(1.3)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawCartoonTail(in ctx: CGContext, spec: CartoonTailSpec) {
        ctx.saveGState()
        ctx.translateBy(x: spec.origin.x, y: spec.origin.y)
        let palette = spec.palette
        if palette.tailStyle == .stubbyCorgi {
            ctx.rotate(by: sin(spec.phase * 2.2) * 0.4)
            let oval = CGRect(x: -5.4, y: -3.6, width: 6.4, height: 4.8)
            ctx.setFillColor(palette.mid)
            ctx.fillEllipse(in: oval)
            ctx.setStrokeColor(spec.outline)
            ctx.setLineWidth(1.4)
            ctx.strokeEllipse(in: oval)
        } else if palette.tailStyle == .curlyShiba {
            ctx.rotate(by: sin(spec.phase * 1.6) * 0.16)
            let oval = CGRect(x: -6.4, y: -9.1, width: 9.2, height: 9.2)
            ctx.setFillColor(palette.mid)
            ctx.fillEllipse(in: oval)
            ctx.setStrokeColor(spec.outline)
            ctx.setLineWidth(1.4)
            ctx.strokeEllipse(in: oval)
        } else {
            let sway = spec.isSleep ? sin(spec.phase) * 1.2 : sin(spec.phase) * 3.6
            let tip = CGPoint(x: spec.isSleep ? -6 : -7.5, y: spec.isSleep ? 3.5 : -10 + sway)
            ctx.setStrokeColor(spec.outline)
            ctx.setLineWidth(4.4)
            ctx.move(to: CGPoint(x: 1, y: 0))
            ctx.addQuadCurve(to: tip, control: CGPoint(x: -8, y: -2))
            ctx.strokePath()
            ctx.setStrokeColor(palette.companion == .ragdollCat ? palette.marking : palette.mid)
            ctx.setLineWidth(2.1)
            ctx.move(to: CGPoint(x: 1, y: 0))
            ctx.addQuadCurve(to: tip, control: CGPoint(x: -8, y: -2))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func drawCartoonHead(
        in ctx: CGContext,
        palette: PetEmoji3DPalette,
        outline: CGColor,
        metrics: ComposerStatusBarPetBodyMetrics,
        headState: HeadPoseState
    ) {
        let headR = palette.isCat ? 7.6 : 7.8
        drawCartoonEar(in: ctx, spec: CartoonEarSpec(
            origin: CGPoint(x: -2.5, y: -headR + 1.5), earSize: metrics.earSize,
            palette: palette, outline: outline, tilt: headState.earTilt - 0.12, isBack: true
        ))

        let headRect = CGRect(x: -headR * 1.08, y: -headR * 0.94, width: headR * 2.16, height: headR * 1.88)
        let headPath = CGPath(ellipseIn: headRect, transform: nil)
        ctx.setFillColor(palette.mid)
        ctx.addPath(headPath)
        ctx.fillPath()

        ctx.saveGState()
        ctx.addPath(headPath)
        ctx.clip()
        ctx.setFillColor(palette.bellyTop)
        ctx.fillEllipse(in: CGRect(x: 3.2 - 5.8, y: 3.4 - 4.6, width: 11.6, height: 9.2))
        ctx.restoreGState()

        ctx.setStrokeColor(outline)
        ctx.setLineWidth(1.45)
        ctx.strokeEllipse(in: headRect)

        drawCartoonEar(in: ctx, spec: CartoonEarSpec(
            origin: CGPoint(x: 2.4, y: -headR + 1.8), earSize: metrics.earSize,
            palette: palette, outline: outline, tilt: headState.earTilt + 0.08, isBack: false
        ))

        if headState.happy || headState.blinking || headState.sleep {
            ctx.setStrokeColor(outline)
            ctx.setLineWidth(1.4)
            ctx.addArc(center: CGPoint(x: 4.2, y: -0.4), radius: 1.7, startAngle: 0.15, endAngle: .pi - 0.15, clockwise: headState.happy)
            ctx.strokePath()
        } else {
            ctx.setFillColor(palette.irisCore)
            ctx.fillEllipse(in: CGRect(x: 2.7, y: -2.1, width: 3.0, height: 3.0))
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: 4.1, y: -1.6, width: 1.0, height: 1.0))
        }

        ctx.setFillColor(palette.nose)
        ctx.fillEllipse(in: CGRect(x: headR * 1.02 - 1.2, y: 0.1, width: 2.4, height: 1.8))
    }

    private static func drawCartoonEar(in ctx: CGContext, spec: CartoonEarSpec) {
        ctx.saveGState()
        ctx.translateBy(x: spec.origin.x, y: spec.origin.y)
        ctx.rotate(by: spec.tilt)
        let h = spec.earSize
        let w = spec.palette.companion == .corgi ? 4.2 : 3.5
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -w * 0.55, y: 2.2))
        path.addQuadCurve(to: CGPoint(x: w * 0.55, y: 2.0), control: CGPoint(x: 0, y: -h * 1.25))
        path.closeSubpath()

        let fillColor = spec.palette.companion == .ragdollCat
            ? spec.palette.marking
            : (spec.isBack ? spec.palette.dark : spec.palette.mid)
        ctx.setFillColor(fillColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(spec.outline)
        ctx.setLineWidth(1.35)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }
}
