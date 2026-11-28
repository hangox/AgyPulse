import AgyPulseCore
import AppKit
import CoreGraphics
import SwiftUI

/// 光束纹理离屏绘制请求参数
struct OpticalBeamTextureRequest {
    let size: CGSize
    let beamWidth: Double
    let style: ComposerStatusBarMotionStyle
    let color: CGColor
    let isDark: Bool
    let scale: CGFloat
}

/// 状态条光束离屏纹理渲染器（每个样式与尺寸仅渲染一次 CGImage，交由 CoreAnimation GPU 平移合成）
@MainActor
enum OpticalTextureRenderer {
    private static let rgbSpace = CGColorSpaceCreateDeviceRGB()

    private struct DrawContext {
        let centerX: Double
        let height: Double
        let beamWidth: Double
        let color: CGColor
        let softWhite: CGColor
        let isDark: Bool
    }

    static func renderStaticFallback(
        size: CGSize,
        style: ComposerStatusBarMotionStyle,
        color: CGColor,
        isDark: Bool,
        scale: CGFloat
    ) -> CGImage? {
        drawFlippedImage(size: size, scale: scale) { ctx in
            let baseAlpha: CGFloat = isDark ? 0.28 : 0.34
            ctx.setFillColor(color.copy(alpha: baseAlpha) ?? color)
            ctx.fill(CGRect(x: 10, y: size.height - 1.4, width: max(0, size.width - 20), height: 1.4))
            if style == .diffusionReflect {
                ctx.setFillColor(color.copy(alpha: baseAlpha * 0.35) ?? color)
                ctx.fill(CGRect(x: 18, y: 0, width: max(0, size.width - 36), height: 1.0))
            }
        }
    }

    static func renderMovingBeam(_ request: OpticalBeamTextureRequest) -> CGImage? {
        guard let spec = OpticalRenderStyleSpec.resolve(for: request.style) else { return nil }
        let softWhite = ComposerStatusBarOpticalPalette.resolveCGColor(SemanticTokens.textPrimarySpec.dark.color)
        let draw = DrawContext(
            centerX: request.size.width * 0.5,
            height: request.size.height,
            beamWidth: request.beamWidth,
            color: request.color,
            softWhite: softWhite,
            isDark: request.isDark
        )
        let isTwoRow = request.size.height >= 42

        return drawFlippedImage(size: request.size, scale: request.scale) { ctx in
            let poolHeight = isTwoRow ? spec.poolHeightTwoRow : spec.poolHeightSingle
            let poolAlpha = request.isDark ? spec.poolDarkAlpha : spec.poolLightAlpha
            if poolHeight > 0 && poolAlpha > 0.001 {
                drawEllipticalPool(in: ctx, draw: draw, radiusY: poolHeight, peakAlpha: poolAlpha)
            }
            if spec.withGlassReflection {
                drawInternalRefractionVeil(in: ctx, draw: draw)
                drawTopInternalReflection(in: ctx, draw: draw)
            }
            drawBottomCoreLine(in: ctx, draw: draw, spec: spec)
        }
    }

    private static func drawFlippedImage(
        size: CGSize,
        scale: CGFloat,
        body: (CGContext) -> Void
    ) -> CGImage? {
        let pxW = max(1, Int((size.width * scale).rounded()))
        let pxH = max(1, Int((size.height * scale).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: rgbSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)
        body(ctx)
        return ctx.makeImage()
    }

    private static func drawBottomCoreLine(
        in ctx: CGContext,
        draw: DrawContext,
        spec: OpticalRenderStyleSpec
    ) {
        let peakAlpha = draw.isDark ? spec.coreDarkAlpha : spec.coreLightAlpha
        let rect = CGRect(
            x: draw.centerX - draw.beamWidth * 0.5,
            y: draw.height - spec.coreLineHeight,
            width: draw.beamWidth,
            height: spec.coreLineHeight
        )
        fillHorizontalGradient(
            in: ctx,
            rect: rect,
            stops: [
                (0.0, draw.color.copy(alpha: 0.0) ?? draw.color),
                (0.24, draw.color.copy(alpha: peakAlpha * 0.42) ?? draw.color),
                (0.50, draw.color.copy(alpha: peakAlpha) ?? draw.color),
                (0.76, draw.color.copy(alpha: peakAlpha * 0.42) ?? draw.color),
                (1.0, draw.color.copy(alpha: 0.0) ?? draw.color),
            ]
        )
        if spec.withInnerCoreTint {
            let coreW = draw.beamWidth * 0.34
            let coreH = min(1.0, spec.coreLineHeight)
            let coreRect = CGRect(x: draw.centerX - coreW * 0.5, y: draw.height - coreH, width: coreW, height: coreH)
            fillHorizontalGradient(
                in: ctx,
                rect: coreRect,
                stops: [
                    (0.0, draw.softWhite.copy(alpha: 0.0) ?? draw.softWhite),
                    (0.50, draw.softWhite.copy(alpha: peakAlpha * 0.38) ?? draw.softWhite),
                    (1.0, draw.softWhite.copy(alpha: 0.0) ?? draw.softWhite),
                ]
            )
        }
    }

    private static func drawEllipticalPool(
        in ctx: CGContext,
        draw: DrawContext,
        radiusY: Double,
        peakAlpha: Double
    ) {
        let radiusX = draw.beamWidth * 0.58
        guard radiusX > 1, radiusY > 1, peakAlpha > 0.001,
              let gradient = makeGradient([
                  (0.0, draw.color.copy(alpha: peakAlpha) ?? draw.color),
                  (0.38, draw.color.copy(alpha: peakAlpha * 0.48) ?? draw.color),
                  (0.74, draw.color.copy(alpha: peakAlpha * 0.14) ?? draw.color),
                  (1.0, draw.color.copy(alpha: 0.0) ?? draw.color),
              ]) else {
            return
        }
        ctx.saveGState()
        ctx.translateBy(x: draw.centerX, y: draw.height)
        ctx.scaleBy(x: 1.0, y: max(0.01, radiusY / radiusX))
        ctx.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radiusX, options: [])
        ctx.restoreGState()
    }

    private static func drawInternalRefractionVeil(in ctx: CGContext, draw: DrawContext) {
        let skewDx = draw.height * tan(18.0 * .pi / 180.0)
        let veilW = draw.beamWidth * 0.54
        let x0 = draw.centerX - veilW * 0.5
        let x1 = draw.centerX + veilW * 0.5
        let peak = draw.isDark ? 0.068 : 0.11
        let midColor = draw.isDark
            ? (draw.color.copy(alpha: peak) ?? draw.color)
            : (draw.softWhite.copy(alpha: peak * 1.15) ?? draw.softWhite)
        guard let gradient = makeGradient([
            (0.0, draw.color.copy(alpha: 0.0) ?? draw.color),
            (0.32, draw.color.copy(alpha: peak * 0.65) ?? draw.color),
            (0.50, midColor),
            (0.72, draw.color.copy(alpha: peak * 0.45) ?? draw.color),
            (1.0, draw.color.copy(alpha: 0.0) ?? draw.color),
        ]) else {
            return
        }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x0, y: draw.height))
        path.addLine(to: CGPoint(x: x1, y: draw.height))
        path.addLine(to: CGPoint(x: x1 + skewDx, y: 0))
        path.addLine(to: CGPoint(x: x0 + skewDx, y: 0))
        path.closeSubpath()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(gradient, start: CGPoint(x: x0, y: draw.height), end: CGPoint(x: x1 + skewDx, y: 0), options: [])
        ctx.restoreGState()
    }

    private static func drawTopInternalReflection(in ctx: CGContext, draw: DrawContext) {
        let topCx = draw.centerX + 14.0
        let topW = draw.beamWidth * 0.62
        let topRect = CGRect(x: topCx - topW * 0.5, y: 0, width: topW, height: 1.0)
        let peak = draw.isDark ? 0.24 : 0.30
        let centerColor = draw.isDark
            ? (draw.softWhite.copy(alpha: peak * 0.92) ?? draw.softWhite)
            : (draw.color.copy(alpha: peak) ?? draw.color)
        fillHorizontalGradient(
            in: ctx,
            rect: topRect,
            stops: [
                (0.0, draw.color.copy(alpha: 0.0) ?? draw.color),
                (0.30, draw.color.copy(alpha: peak * 0.55) ?? draw.color),
                (0.50, centerColor),
                (0.70, draw.color.copy(alpha: peak * 0.55) ?? draw.color),
                (1.0, draw.color.copy(alpha: 0.0) ?? draw.color),
            ]
        )
    }

    private static func fillHorizontalGradient(in ctx: CGContext, rect: CGRect, stops: [(CGFloat, CGColor)]) {
        guard rect.width > 0, rect.height > 0, let gradient = makeGradient(stops) else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.midY),
            end: CGPoint(x: rect.maxX, y: rect.midY),
            options: []
        )
        ctx.restoreGState()
    }

    private static func makeGradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient? {
        let colors = stops.map(\.1) as CFArray
        var locations = stops.map(\.0)
        return CGGradient(colorsSpace: rgbSpace, colors: colors, locations: &locations)
    }
}

private struct OpticalRenderStyleSpec {
    let poolHeightSingle: Double
    let poolHeightTwoRow: Double
    let poolDarkAlpha: Double
    let poolLightAlpha: Double
    let coreLineHeight: Double
    let coreDarkAlpha: Double
    let coreLightAlpha: Double
    let withInnerCoreTint: Bool
    let withGlassReflection: Bool

    static func resolve(for style: ComposerStatusBarMotionStyle) -> OpticalRenderStyleSpec? {
        switch style {
        case .off:
            return nil
        case .plainLine:
            return OpticalRenderStyleSpec(
                poolHeightSingle: 0, poolHeightTwoRow: 0, poolDarkAlpha: 0, poolLightAlpha: 0,
                coreLineHeight: 1.5, coreDarkAlpha: 0.72, coreLightAlpha: 0.78,
                withInnerCoreTint: false, withGlassReflection: false
            )
        case .subtleDiffusion:
            return OpticalRenderStyleSpec(
                poolHeightSingle: 6.5, poolHeightTwoRow: 9.0, poolDarkAlpha: 0.16, poolLightAlpha: 0.14,
                coreLineHeight: 1.25, coreDarkAlpha: 0.56, coreLightAlpha: 0.62,
                withInnerCoreTint: false, withGlassReflection: false
            )
        case .softDiffusion:
            return OpticalRenderStyleSpec(
                poolHeightSingle: 12.5, poolHeightTwoRow: 17.0, poolDarkAlpha: 0.27, poolLightAlpha: 0.23,
                coreLineHeight: 1.4, coreDarkAlpha: 0.72, coreLightAlpha: 0.78,
                withInnerCoreTint: true, withGlassReflection: false
            )
        case .diffusionReflect:
            return OpticalRenderStyleSpec(
                poolHeightSingle: 12.5, poolHeightTwoRow: 17.0, poolDarkAlpha: 0.26, poolLightAlpha: 0.22,
                coreLineHeight: 1.4, coreDarkAlpha: 0.74, coreLightAlpha: 0.80,
                withInnerCoreTint: true, withGlassReflection: true
            )
        }
    }
}
