import AgyPulseCore
import SwiftUI

/// 一比一还原交互原型的「紧致双翼 + Q 弹水熔断（Liquid Bridge Pinch-off）」连续 Animatable 玻璃路径
struct LiquidBridgeSplitBarShape: Shape {
    var progress: CGFloat
    let gapCenterX: CGFloat
    let gapHalfWidth: CGFloat
    let cornerRadius: CGFloat
    var fillet: CGFloat = AgyMotion.statusBarSplitFilletPt
    var tPinch: CGFloat = AgyMotion.statusBarSplitPinchThreshold

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard rect.width > 12, rect.height > 6 else {
            return Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
        }
        let width = rect.width
        let height = rect.height
        let outerR = min(cornerRadius, height * 0.5, width * 0.25)
        let clampedT = min(max(progress, 0), 1.08)
        let clampedTPinch = min(max(tPinch, 0.25), 0.65)
        let clampedFillet = min(max(fillet, 2.5), height * 0.45)
        let centerX = min(max(gapCenterX, outerR + 36), width - outerR - 36)

        if clampedT <= 0.001 {
            return Path(roundedRect: rect, cornerRadius: outerR, style: .continuous)
        }
        if clampedT <= clampedTPinch {
            return buildPinchingBridgePath(
                in: rect,
                outerR: outerR,
                centerX: centerX,
                fillet: clampedFillet,
                uRatio: min(max(clampedT / clampedTPinch, 0), 1)
            )
        }
        let vRaw = (clampedT - clampedTPinch) / (1.0 - clampedTPinch)
        return buildTightSplitPillPaths(
            in: rect,
            outerR: outerR,
            centerX: centerX,
            vRatio: min(max(vRaw, 0), 1.08)
        )
    }

    struct PinchHighlightLine {
        let x1: CGFloat
        let x2: CGFloat
        let y: CGFloat
        let opacity: Double
    }

    /// 液桥拉丝期的中心折光高光线段（仅在连通颈缩期显示）
    static func pinchHighlight(
        in rect: CGRect,
        progress: CGFloat,
        gapCenterX: CGFloat,
        gapHalfWidth: CGFloat,
        fillet: CGFloat = AgyMotion.statusBarSplitFilletPt,
        tPinch: CGFloat = AgyMotion.statusBarSplitPinchThreshold
    ) -> PinchHighlightLine? {
        let clampedT = min(max(progress, 0), 1.08)
        let clampedTPinch = min(max(tPinch, 0.25), 0.65)
        guard clampedT > 0.001, clampedT <= clampedTPinch else {
            return nil
        }
        let u = min(max(clampedT / clampedTPinch, 0), 1)
        guard u > 0.12 else { return nil }
        let uWide = pow(u, 0.88)
        let shoulderHalf = lerp(18, gapHalfWidth + fillet * 1.15, uWide)
        let centerX = min(max(gapCenterX, 45), rect.width - 45)
        return PinchHighlightLine(
            x1: rect.minX + centerX - shoulderHalf * 0.45,
            x2: rect.minX + centerX + shoulderHalf * 0.45,
            y: rect.midY,
            opacity: sin(Double(u) * .pi) * 0.85
        )
    }
}

private extension LiquidBridgeSplitBarShape {
    struct PinchBridgeCurveParams {
        let startX: CGFloat
        let endX: CGFloat
        let centerX: CGFloat
        let edgeY: CGFloat
        let bridgeY: CGFloat
        let ctrlSpan: CGFloat
    }

    struct TightWingGeometry {
        let rect: CGRect
        let outerR: CGFloat
        let innerEdgeX: CGFloat
        let innerR: CGFloat
        let tipPull: CGFloat
    }

    func buildPinchingBridgePath(
        in rect: CGRect,
        outerR: CGFloat,
        centerX: CGFloat,
        fillet: CGFloat,
        uRatio: CGFloat
    ) -> Path {
        let width = rect.width
        let height = rect.height
        let uNeck = pow(uRatio, 1.35)
        let uWide = pow(uRatio, 0.88)
        let neckHalfH = Self.lerp(height * 0.5, 0.45, uNeck)
        let yTopBridge = rect.minY + height * 0.5 - neckHalfH
        let yBotBridge = rect.minY + height * 0.5 + neckHalfH
        let shoulderHalf = Self.lerp(18, gapHalfWidth + fillet * 1.15, uWide)
        let sxLeft = max(outerR + 12, centerX - shoulderHalf)
        let sxRight = min(width - outerR - 12, centerX + shoulderHalf)
        let ctrlSpan = (centerX - sxLeft) * 0.52

        let ox = rect.minX
        let oy = rect.minY
        var path = Path()
        path.move(to: CGPoint(x: ox + outerR, y: oy))
        path.addLine(to: CGPoint(x: ox + sxLeft, y: oy))
        appendPinchBridgeCurves(
            to: &path,
            params: PinchBridgeCurveParams(
                startX: ox + sxLeft, endX: ox + sxRight, centerX: ox + centerX,
                edgeY: oy, bridgeY: yTopBridge, ctrlSpan: ctrlSpan
            )
        )
        path.addLine(to: CGPoint(x: ox + width - outerR, y: oy))
        appendRightEndCap(to: &path, rect: rect, outerR: outerR)
        path.addLine(to: CGPoint(x: ox + sxRight, y: oy + height))
        appendPinchBridgeCurves(
            to: &path,
            params: PinchBridgeCurveParams(
                startX: ox + sxRight, endX: ox + sxLeft, centerX: ox + centerX,
                edgeY: oy + height, bridgeY: yBotBridge, ctrlSpan: -ctrlSpan
            )
        )
        path.addLine(to: CGPoint(x: ox + outerR, y: oy + height))
        appendLeftEndCap(to: &path, rect: rect, outerR: outerR)
        path.closeSubpath()
        return path
    }

    func appendPinchBridgeCurves(to path: inout Path, params: PinchBridgeCurveParams) {
        path.addCurve(
            to: CGPoint(x: params.centerX, y: params.bridgeY),
            control1: CGPoint(x: params.startX + params.ctrlSpan, y: params.edgeY),
            control2: CGPoint(x: params.centerX - params.ctrlSpan * 0.65, y: params.bridgeY)
        )
        path.addCurve(
            to: CGPoint(x: params.endX, y: params.edgeY),
            control1: CGPoint(x: params.centerX + params.ctrlSpan * 0.65, y: params.bridgeY),
            control2: CGPoint(x: params.endX - params.ctrlSpan, y: params.edgeY)
        )
    }

    func buildTightSplitPillPaths(
        in rect: CGRect,
        outerR: CGFloat,
        centerX: CGFloat,
        vRatio: CGFloat
    ) -> Path {
        let clampedV = min(max(vRatio, 0), 1)
        let snapRecoil = 1.0 - pow(1.0 - clampedV, 2.3)
        let tipPull = exp(-vRatio * 6.2) * (gapHalfWidth * 0.48)
        let lInnerRight = min(max(Self.lerp(centerX - 5, centerX - gapHalfWidth, snapRecoil), outerR + 20), centerX - 10)
        let rInnerLeft = min(max(Self.lerp(centerX + 5, centerX + gapHalfWidth, snapRecoil), centerX + 10), rect.width - outerR - 20)
        let innerR = Self.lerp(4.5, outerR, snapRecoil)

        var path = Path()
        appendLeftTightWing(
            to: &path,
            geom: TightWingGeometry(rect: rect, outerR: outerR, innerEdgeX: lInnerRight, innerR: innerR, tipPull: tipPull)
        )
        appendRightTightWing(
            to: &path,
            geom: TightWingGeometry(rect: rect, outerR: outerR, innerEdgeX: rInnerLeft, innerR: innerR, tipPull: tipPull)
        )
        return path
    }

    func appendLeftTightWing(to path: inout Path, geom: TightWingGeometry) {
        let ox = geom.rect.minX
        let oy = geom.rect.minY
        let h = geom.rect.height
        path.move(to: CGPoint(x: ox + geom.outerR, y: oy))
        path.addLine(to: CGPoint(x: ox + geom.innerEdgeX - geom.innerR, y: oy))
        path.addQuadCurve(
            to: CGPoint(x: ox + geom.innerEdgeX + geom.tipPull * 0.18, y: oy + h * 0.5),
            control: CGPoint(x: ox + geom.innerEdgeX, y: oy)
        )
        path.addQuadCurve(
            to: CGPoint(x: ox + geom.innerEdgeX - geom.innerR, y: oy + h),
            control: CGPoint(x: ox + geom.innerEdgeX, y: oy + h)
        )
        path.addLine(to: CGPoint(x: ox + geom.outerR, y: oy + h))
        appendLeftEndCap(to: &path, rect: geom.rect, outerR: geom.outerR)
        path.closeSubpath()
    }

    func appendRightTightWing(to path: inout Path, geom: TightWingGeometry) {
        let ox = geom.rect.minX
        let oy = geom.rect.minY
        let w = geom.rect.width
        let h = geom.rect.height
        path.move(to: CGPoint(x: ox + geom.innerEdgeX + geom.innerR, y: oy))
        path.addLine(to: CGPoint(x: ox + w - geom.outerR, y: oy))
        appendRightEndCap(to: &path, rect: geom.rect, outerR: geom.outerR)
        path.addLine(to: CGPoint(x: ox + geom.innerEdgeX + geom.innerR, y: oy + h))
        path.addQuadCurve(
            to: CGPoint(x: ox + geom.innerEdgeX - geom.tipPull * 0.18, y: oy + h * 0.5),
            control: CGPoint(x: ox + geom.innerEdgeX, y: oy + h)
        )
        path.addQuadCurve(
            to: CGPoint(x: ox + geom.innerEdgeX + geom.innerR, y: oy),
            control: CGPoint(x: ox + geom.innerEdgeX, y: oy)
        )
        path.closeSubpath()
    }

    func appendRightEndCap(to path: inout Path, rect: CGRect, outerR: CGFloat) {
        let ox = rect.minX
        let oy = rect.minY
        let w = rect.width
        let h = rect.height
        path.addArc(
            center: CGPoint(x: ox + w - outerR, y: oy + outerR),
            radius: outerR, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false
        )
        path.addLine(to: CGPoint(x: ox + w, y: oy + h - outerR))
        path.addArc(
            center: CGPoint(x: ox + w - outerR, y: oy + h - outerR),
            radius: outerR, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false
        )
    }

    func appendLeftEndCap(to path: inout Path, rect: CGRect, outerR: CGFloat) {
        let ox = rect.minX
        let oy = rect.minY
        let h = rect.height
        path.addArc(
            center: CGPoint(x: ox + outerR, y: oy + h - outerR),
            radius: outerR, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false
        )
        path.addLine(to: CGPoint(x: ox, y: oy + outerR))
        path.addArc(
            center: CGPoint(x: ox + outerR, y: oy + outerR),
            radius: outerR, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false
        )
    }

    static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }
}

/// 跟随水熔断 Shape 实时挖空的 Even-Odd 外部阴影层（确保液桥与双翼中心零染灰）
struct LiquidBridgeExternalShadowLayer: View {
    let shape: LiquidBridgeSplitBarShape
    let isDarkBackdrop: Bool

    var body: some View {
        let shadowColor = isDarkBackdrop
            ? Color.black.opacity(0.22)
            : Color(red: 0.059, green: 0.090, blue: 0.165).opacity(0.05)
        let offsetY: CGFloat = isDarkBackdrop ? 1.5 : 1.2
        let blurRadius: CGFloat = isDarkBackdrop ? 4.0 : 3.5

        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let bleed: CGFloat = 28
            shape
                .fill(shadowColor)
                .frame(width: w, height: h)
                .offset(x: 0, y: offsetY)
                .blur(radius: blurRadius)
                .frame(width: w + bleed, height: h + bleed)
                .mask {
                    LiquidBridgeHoleCutoutShape(shape: shape, innerSize: CGSize(width: w, height: h))
                        .fill(style: FillStyle(eoFill: true))
                }
                .position(x: w / 2.0, y: h / 2.0)
        }
        .allowsHitTesting(false)
    }
}

private struct LiquidBridgeHoleCutoutShape: Shape {
    let shape: LiquidBridgeSplitBarShape
    let innerSize: CGSize

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        let innerRect = CGRect(
            x: rect.midX - innerSize.width / 2.0,
            y: rect.midY - innerSize.height / 2.0,
            width: innerSize.width,
            height: innerSize.height
        )
        path.addPath(shape.path(in: innerRect))
        return path
    }
}

extension View {
    @ViewBuilder
    func applyLiquidBridgeGlassEffect(shape: LiquidBridgeSplitBarShape, useRegular: Bool) -> some View {
        if #available(macOS 26.0, *) {
            let glass: Glass = useRegular ? .regular : .clear
            self.glassEffect(glass, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }
}
