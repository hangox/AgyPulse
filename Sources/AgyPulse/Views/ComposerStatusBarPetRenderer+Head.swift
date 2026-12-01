import AgyPulseCore
import CoreGraphics

/// 屋顶 3D 精致 Emoji 头部、双耳与玻璃珠大眼绘制扩展
extension ComposerStatusBarPetRenderer {
    static func drawHead(
        in ctx: CGContext,
        palette: PetEmoji3DPalette,
        headState: HeadPoseState
    ) {
        let headR = palette.isCat ? 7.8 : 8.0
        let metrics = ComposerStatusBarPetBodyMetrics.metrics(for: palette.companion)

        drawEar(
            in: ctx, origin: CGPoint(x: -2.5, y: -headR + 1.5), earSize: metrics.earSize,
            palette: palette, tilt: headState.earTilt - 0.12
        )

        let headOval = CGRect(x: -headR * 1.08, y: -headR * 0.94, width: headR * 2.16, height: headR * 1.88)
        let headPath = CGPath(ellipseIn: headOval, transform: nil)
        fillRadialGradient(
            in: ctx, path: headPath,
            geom: RadialGradientGeom(
                start: CGPoint(x: -1.5, y: -headR * 0.45), startRadius: 1.2,
                end: .zero, endRadius: headR * 1.18
            ),
            stops: [(0, palette.light), (0.62, palette.mid), (1, palette.dark)]
        )

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.addPath(headPath)
        ctx.clip()
        drawHeadCoatPattern(in: ctx, headR: headR, palette: palette)
        ctx.restoreGState()

        drawEar(
            in: ctx, origin: CGPoint(x: 2.4, y: -headR + 1.8), earSize: metrics.earSize,
            palette: palette, tilt: headState.earTilt + 0.08, isBack: false
        )

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        drawFaceFeatures(in: ctx, headR: headR, palette: palette, headState: headState)
        ctx.restoreGState()
    }

    private static func drawHeadCoatPattern(
        in ctx: CGContext,
        headR: Double,
        palette: PetEmoji3DPalette
    ) {
        if palette.isCat {
            let muzzleRect = CGRect(x: 3.3 - 5.9, y: 3.6 - 4.7, width: 11.8, height: 9.4)
            fillRadialGradient(
                in: ctx, path: CGPath(ellipseIn: muzzleRect, transform: nil),
                geom: RadialGradientGeom(start: CGPoint(x: 3.2, y: 2.4), startRadius: 0.8, end: CGPoint(x: 3.2, y: 3.6), endRadius: 6.2),
                stops: [(0, palette.bellyTop), (1, palette.bellyShade)]
            )
            if palette.companion == .orangeCat {
                drawSoftStripes(in: ctx, color: palette.marking, origin: CGPoint(x: 0.5, y: -headR + 0.8))
            } else if palette.companion == .calicoCat {
                ctx.setFillColor(palette.marking)
                ctx.fillEllipse(in: CGRect(x: -5.2, y: -headR * 0.9, width: 7.4, height: 6.2))
                ctx.setFillColor(palette.markingDark)
                ctx.fillEllipse(in: CGRect(x: 0.8, y: -headR * 0.85, width: 6.2, height: 5.0))
            } else if palette.companion == .ragdollCat {
                let maskRect = CGRect(x: 3.6 - 4.0, y: -1.0 - 3.0, width: 8.0, height: 6.0)
                let maskColor = palette.marking
                fillRadialGradient(
                    in: ctx, path: CGPath(ellipseIn: maskRect, transform: nil),
                    geom: RadialGradientGeom(
                        start: CGPoint(x: 3.5, y: -1.0), startRadius: 0.6,
                        end: CGPoint(x: 3.5, y: -1.0), endRadius: 4.2
                    ),
                    stops: [(0, maskColor.copy(alpha: 0.56) ?? maskColor), (1, maskColor.copy(alpha: 0) ?? maskColor)]
                )
            }
        } else {
            let cheekRect = CGRect(x: 3.9 - 6.1, y: 3.2 - 4.7, width: 12.2, height: 9.4)
            fillRadialGradient(
                in: ctx, path: CGPath(ellipseIn: cheekRect, transform: nil),
                geom: RadialGradientGeom(start: CGPoint(x: 3.6, y: 2.4), startRadius: 1.0, end: CGPoint(x: 3.8, y: 3.2), endRadius: 6.5),
                stops: [(0, palette.bellyTop), (1, palette.bellyShade)]
            )
            if palette.companion == .corgi {
                ctx.setFillColor(palette.bellyTop)
                ctx.fillEllipse(in: CGRect(x: 4.8 - 1.8, y: -2.2 - 4.6, width: 3.6, height: 9.2))
            }
        }

        let crownRect = CGRect(x: 1.2 - 4.8, y: -headR * 0.45 - 2.4, width: 9.6, height: 4.8)
        fillRadialGradient(
            in: ctx, path: CGPath(ellipseIn: crownRect, transform: nil),
            geom: RadialGradientGeom(
                start: CGPoint(x: 1.2, y: -headR * 0.55), startRadius: 0.4,
                end: CGPoint(x: 1.2, y: -headR * 0.45), endRadius: 5.2
            ),
            stops: [(0, CGColor(red: 1, green: 1, blue: 1, alpha: 0.45)), (1, CGColor(red: 1, green: 1, blue: 1, alpha: 0))]
        )
    }

    private static func drawFaceFeatures(
        in ctx: CGContext,
        headR: Double,
        palette: PetEmoji3DPalette,
        headState: HeadPoseState
    ) {
        if palette.companion == .husky {
            ctx.setFillColor(palette.bellyTop)
            ctx.fillEllipse(in: CGRect(x: 3.2, y: -4.2, width: 3.4, height: 2.2))
        }

        if !headState.sleep && (palette.companion == .shiba || palette.companion == .husky) {
            ctx.setFillColor(palette.bellyTop)
            ctx.fillEllipse(in: CGRect(x: 3.5 - 1.35, y: -3.2 - 0.92, width: 2.7, height: 1.84))
        }

        let blushRect = CGRect(x: 2.6 - 2.2, y: 2.2 - 1.3, width: 4.4, height: 2.6)
        fillRadialGradient(
            in: ctx, path: CGPath(ellipseIn: blushRect, transform: nil),
            geom: RadialGradientGeom(start: CGPoint(x: 2.6, y: 2.2), startRadius: 0.2, end: CGPoint(x: 2.6, y: 2.2), endRadius: 2.2),
            stops: [(0, PetEmoji3DPalette.cgColor(0xF472B6, alpha: 0.65)), (1, PetEmoji3DPalette.cgColor(0xF472B6, alpha: 0))]
        )

        drawEye(in: ctx, palette: palette, headState: headState)

        let noseX = headR * 1.01
        let noseY = 0.95
        ctx.setFillColor(palette.nose)
        ctx.fillEllipse(in: CGRect(x: noseX - 1.35, y: noseY - 0.96, width: 2.7, height: 1.92))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.72))
        ctx.fillEllipse(in: CGRect(x: noseX - 0.72, y: noseY - 0.52, width: 0.84, height: 0.44))

        if headState.tongue {
            let tongueRect = CGRect(x: headR * 0.91 - 1.38, y: 3.2 - 1.85, width: 2.76, height: 3.7)
            fillLinearGradient(
                in: ctx, path: CGPath(ellipseIn: tongueRect, transform: nil),
                start: CGPoint(x: 0, y: 2.2), end: CGPoint(x: 0, y: 5.2),
                stops: [(0, PetEmoji3DPalette.cgColor(0xFB7185)), (1, PetEmoji3DPalette.cgColor(0xE11D48))]
            )
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.38))
            ctx.fillEllipse(in: CGRect(x: headR * 0.90 - 0.45, y: 2.0, width: 0.9, height: 1.4))
        }

        if palette.isCat {
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x5A381D, alpha: 0.42))
            ctx.setLineWidth(0.65)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: 4.2, y: 1.5))
            ctx.addLine(to: CGPoint(x: 0.2, y: 0.9))
            ctx.move(to: CGPoint(x: 4.2, y: 2.5))
            ctx.addLine(to: CGPoint(x: 0.3, y: 3.1))
            ctx.strokePath()
        }
    }

    private static func drawEye(in ctx: CGContext, palette: PetEmoji3DPalette, headState: HeadPoseState) {
        let eyeX = 4.3
        let eyeY = -0.6
        if headState.happy {
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x4A2E1A))
            ctx.setLineWidth(1.45)
            ctx.setLineCap(.round)
            ctx.addArc(center: CGPoint(x: eyeX, y: eyeY + 0.7), radius: 1.85, startAngle: .pi * 1.1, endAngle: .pi * 1.9, clockwise: false)
            ctx.strokePath()
            return
        }
        if headState.blinking || headState.sleep {
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x4A2E1A))
            ctx.setLineWidth(1.35)
            ctx.setLineCap(.round)
            ctx.addArc(center: CGPoint(x: eyeX, y: eyeY - 0.3), radius: 1.75, startAngle: 0.15, endAngle: .pi - 0.15, clockwise: false)
            ctx.strokePath()
            return
        }

        let eyeR = palette.isCat ? 1.78 : 1.68
        ctx.setFillColor(CGColor(red: 0.18, green: 0.10, blue: 0.04, alpha: 0.16))
        let socketR = eyeR + 0.35
        ctx.fillEllipse(in: CGRect(x: eyeX - socketR, y: eyeY + 0.25 - socketR, width: socketR * 2, height: socketR * 2))

        let irisRect = CGRect(x: eyeX - eyeR, y: eyeY - eyeR, width: eyeR * 2, height: eyeR * 2)
        fillRadialGradient(
            in: ctx, path: CGPath(ellipseIn: irisRect, transform: nil),
            geom: RadialGradientGeom(
                start: CGPoint(x: eyeX - 0.45, y: eyeY - 0.5), startRadius: 0.2,
                end: CGPoint(x: eyeX + 0.2, y: eyeY + 0.3), endRadius: eyeR
            ),
            stops: [(0, palette.irisCore), (0.75, palette.irisCore), (1, palette.irisGlow)]
        )

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: eyeX - 1.20, y: eyeY - 1.25, width: 1.30, height: 1.30))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.65))
        ctx.fillEllipse(in: CGRect(x: eyeX + 0.24, y: eyeY + 0.27, width: 0.56, height: 0.56))
    }

    private static func drawEar(
        in ctx: CGContext,
        origin: CGPoint,
        earSize: Double,
        palette: PetEmoji3DPalette,
        tilt: Double,
        isBack: Bool = true
    ) {
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.rotate(by: tilt)

        if palette.earStyle == .floppy {
            let floppyRect = CGRect(x: -2.4, y: 0.8, width: 4.6, height: 6.4)
            fillLinearGradient(
                in: ctx, path: CGPath(ellipseIn: floppyRect, transform: nil),
                start: CGPoint(x: 0, y: 0.8), end: CGPoint(x: 0, y: 7.2),
                stops: isBack ? [(0, palette.dark), (1, palette.backDark)] : [(0, palette.mid), (1, palette.dark)]
            )
            ctx.restoreGState()
            return
        }

        let h = earSize
        let w = palette.companion == .corgi ? 4.3 : 3.6

        let outer = CGMutablePath()
        outer.move(to: CGPoint(x: -w * 0.56, y: 2.2))
        outer.addQuadCurve(to: CGPoint(x: w * 0.56, y: 2.0), control: CGPoint(x: 0, y: -h * 1.28))
        outer.closeSubpath()

        let earStops: [(CGFloat, CGColor)]
        if palette.companion == .ragdollCat {
            earStops = [(0, palette.markingDark), (1, palette.marking)]
        } else if isBack {
            earStops = [(0, palette.mid), (1, palette.backDark)]
        } else {
            earStops = [(0, palette.light), (0.6, palette.mid), (1, palette.dark)]
        }
        fillLinearGradient(in: ctx, path: outer, start: CGPoint(x: 0, y: -h), end: CGPoint(x: 0, y: 2.2), stops: earStops)

        if !isBack {
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            let inner = CGMutablePath()
            inner.move(to: CGPoint(x: -w * 0.28, y: 1.5))
            inner.addQuadCurve(to: CGPoint(x: w * 0.28, y: 1.5), control: CGPoint(x: 0, y: -h * 0.78))
            inner.closeSubpath()
            fillLinearGradient(
                in: ctx, path: inner,
                start: CGPoint(x: 0, y: -h * 0.7), end: CGPoint(x: 0, y: 1.6),
                stops: [(0, palette.earInnerBottom), (1, palette.earInnerTop)]
            )
        }
        ctx.restoreGState()
    }
}
