import AgyPulseCore
import AppKit
import CoreGraphics
import Foundation

/// 正式高清分层 PNG 放入前使用的 2.5D 矢量降级立绘生成器（带完整透明通道与搭边爪子轮廓）
enum CornerPetFallbackArtwork {
    fileprivate struct EarGeometry {
        let tip: CGPoint
        let baseLeft: CGPoint
        let baseRight: CGPoint
        let outerColor: CGColor
        let innerColor: CGColor
    }

    /// 生成 Retina 2x 分辨率透明背景角色立绘，尺寸严格对齐 spec 归一化比例
    static func renderBodyImage(
        for spec: CornerPetRigSpec,
        kind: CornerPetKind
    ) -> (nsImage: NSImage, cgImage: CGImage) {
        let scale: CGFloat = 2.0
        let width = max(64, Int((spec.baseWidthPt * Double(scale)).rounded()))
        let height = max(48, Int((spec.baseHeightPt * Double(scale)).rounded()))
        let sizePt = NSSize(width: spec.baseWidthPt, height: spec.baseHeightPt)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )!

        // 将 CoreGraphics 原点翻转到顶左上坐标系，对齐 rig-manifest.json 归一化锚点
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)

        let stageSize = CGSize(width: spec.baseWidthPt, height: spec.baseHeightPt)
        switch kind {
        case .goldenCat:
            drawGoldenCat(in: ctx, size: stageSize, spec: spec)
        case .corgiDog, .corgiRedScarf, .corgiTricolorGeek, .corgiCaramelBowtie:
            drawCorgiDog(in: ctx, size: stageSize, spec: spec)
        }

        let cgImage = ctx.makeImage()!
        let nsImage = NSImage(cgImage: cgImage, size: sizePt)
        return (nsImage, cgImage)
    }
}

private extension CornerPetFallbackArtwork {
    static func drawGoldenCat(in ctx: CGContext, size: CGSize, spec: CornerPetRigSpec) {
        let w = size.width
        let h = size.height
        let pawY = CGFloat(spec.pawAnchorNormalizedY) * h

        drawCatEarsAndTorso(in: ctx, size: size, pawY: pawY)

        let headRect = CGRect(x: w * 0.22, y: h * 0.19, width: w * 0.56, height: h * 0.53)
        drawShadedOval(
            in: ctx,
            rect: headRect,
            topColor: rgba(0.97, 0.84, 0.58, 1),
            bottomColor: rgba(0.85, 0.64, 0.38, 1)
        )

        let muzzleRect = CGRect(x: w * 0.34, y: h * 0.49, width: w * 0.32, height: h * 0.19)
        ctx.setFillColor(rgba(0.99, 0.95, 0.88, 0.95))
        ctx.fillEllipse(in: muzzleRect)

        drawScleraPair(in: ctx, size: size, eyes: spec.eyes)
        drawCuteNoseAndMouth(
            in: ctx,
            center: CGPoint(x: w * 0.5, y: h * 0.55),
            noseColor: rgba(0.93, 0.55, 0.58, 1),
            strokeColor: rgba(0.45, 0.29, 0.18, 0.9)
        )
        drawPawPair(
            in: ctx,
            centers: [CGPoint(x: w * 0.34, y: pawY), CGPoint(x: w * 0.66, y: pawY)],
            radius: CGSize(width: w * 0.082, height: h * 0.095),
            fill: rgba(0.98, 0.93, 0.84, 1),
            padLine: rgba(0.78, 0.58, 0.36, 0.55)
        )
    }

    static func drawCatEarsAndTorso(in ctx: CGContext, size: CGSize, pawY: CGFloat) {
        let w = size.width
        let h = size.height
        let earOuter = rgba(0.84, 0.64, 0.38, 1)
        let earInner = rgba(0.95, 0.72, 0.72, 0.9)
        drawEar(in: ctx, ear: EarGeometry(
            tip: CGPoint(x: w * 0.25, y: h * 0.11),
            baseLeft: CGPoint(x: w * 0.21, y: h * 0.36),
            baseRight: CGPoint(x: w * 0.37, y: h * 0.28),
            outerColor: earOuter,
            innerColor: earInner
        ))
        drawEar(in: ctx, ear: EarGeometry(
            tip: CGPoint(x: w * 0.75, y: h * 0.11),
            baseLeft: CGPoint(x: w * 0.63, y: h * 0.28),
            baseRight: CGPoint(x: w * 0.79, y: h * 0.36),
            outerColor: earOuter,
            innerColor: earInner
        ))

        let bodyRect = CGRect(x: w * 0.17, y: h * 0.45, width: w * 0.66, height: pawY - h * 0.41)
        drawShadedRoundedBody(
            in: ctx,
            rect: bodyRect,
            radius: w * 0.18,
            topColor: rgba(0.95, 0.80, 0.52, 1),
            bottomColor: rgba(0.79, 0.58, 0.33, 1)
        )
    }

    static func drawCorgiDog(in ctx: CGContext, size: CGSize, spec: CornerPetRigSpec) {
        let w = size.width
        let h = size.height
        let pawY = CGFloat(spec.pawAnchorNormalizedY) * h

        drawCorgiEarsAndTorso(in: ctx, size: size, pawY: pawY)

        let headRect = CGRect(x: w * 0.23, y: h * 0.21, width: w * 0.54, height: h * 0.51)
        drawShadedOval(
            in: ctx,
            rect: headRect,
            topColor: rgba(0.95, 0.63, 0.30, 1),
            bottomColor: rgba(0.84, 0.49, 0.20, 1)
        )

        let blazeRect = CGRect(x: w * 0.46, y: h * 0.24, width: w * 0.08, height: h * 0.32)
        ctx.setFillColor(rgba(0.99, 0.98, 0.96, 0.96))
        ctx.addPath(CGPath(roundedRect: blazeRect, cornerWidth: w * 0.04, cornerHeight: w * 0.04, transform: nil))
        ctx.fillPath()

        let snoutRect = CGRect(x: w * 0.33, y: h * 0.49, width: w * 0.34, height: h * 0.21)
        ctx.setFillColor(rgba(0.99, 0.98, 0.96, 0.98))
        ctx.fillEllipse(in: snoutRect)

        drawScleraPair(in: ctx, size: size, eyes: spec.eyes)
        drawCuteNoseAndMouth(
            in: ctx,
            center: CGPoint(x: w * 0.5, y: h * 0.56),
            noseColor: rgba(0.18, 0.14, 0.13, 1),
            strokeColor: rgba(0.32, 0.22, 0.16, 0.92)
        )

        drawPawPair(
            in: ctx,
            centers: [CGPoint(x: w * 0.35, y: pawY), CGPoint(x: w * 0.65, y: pawY)],
            radius: CGSize(width: w * 0.085, height: h * 0.095),
            fill: rgba(0.99, 0.98, 0.96, 1),
            padLine: rgba(0.75, 0.56, 0.40, 0.5)
        )
    }

    static func drawCorgiEarsAndTorso(in ctx: CGContext, size: CGSize, pawY: CGFloat) {
        let w = size.width
        let h = size.height
        let earOuter = rgba(0.89, 0.53, 0.22, 1)
        let earInner = rgba(0.97, 0.78, 0.72, 0.92)
        drawEar(in: ctx, ear: EarGeometry(
            tip: CGPoint(x: w * 0.23, y: h * 0.08),
            baseLeft: CGPoint(x: w * 0.20, y: h * 0.37),
            baseRight: CGPoint(x: w * 0.37, y: h * 0.28),
            outerColor: earOuter,
            innerColor: earInner
        ))
        drawEar(in: ctx, ear: EarGeometry(
            tip: CGPoint(x: w * 0.77, y: h * 0.08),
            baseLeft: CGPoint(x: w * 0.63, y: h * 0.28),
            baseRight: CGPoint(x: w * 0.80, y: h * 0.37),
            outerColor: earOuter,
            innerColor: earInner
        ))

        let bodyRect = CGRect(x: w * 0.17, y: h * 0.46, width: w * 0.66, height: pawY - h * 0.42)
        drawShadedRoundedBody(
            in: ctx,
            rect: bodyRect,
            radius: w * 0.17,
            topColor: rgba(0.93, 0.59, 0.26, 1),
            bottomColor: rgba(0.78, 0.44, 0.17, 1)
        )
        let bibRect = CGRect(x: w * 0.33, y: h * 0.63, width: w * 0.34, height: pawY - h * 0.58)
        ctx.setFillColor(rgba(0.99, 0.98, 0.96, 0.96))
        ctx.fillEllipse(in: bibRect)
    }

    static func drawScleraPair(in ctx: CGContext, size: CGSize, eyes: CornerPetEyesSpec) {
        let tint = rgba(0.99, 0.98, 0.96, 1)
        drawEyeScleraBase(in: ctx, size: size, eye: eyes.left, tint: tint)
        drawEyeScleraBase(in: ctx, size: size, eye: eyes.right, tint: tint)
    }

    static func drawPawPair(
        in ctx: CGContext,
        centers: [CGPoint],
        radius: CGSize,
        fill: CGColor,
        padLine: CGColor
    ) {
        for center in centers {
            drawPaw(in: ctx, center: center, radius: radius, fill: fill, padLine: padLine)
        }
    }

    static func drawEar(in ctx: CGContext, ear: EarGeometry) {
        let path = CGMutablePath()
        path.move(to: ear.baseLeft)
        path.addQuadCurve(
            to: ear.tip,
            control: CGPoint(x: (ear.baseLeft.x + ear.tip.x) * 0.48, y: ear.tip.y + 4)
        )
        path.addQuadCurve(
            to: ear.baseRight,
            control: CGPoint(x: (ear.baseRight.x + ear.tip.x) * 0.52, y: ear.tip.y + 4)
        )
        path.closeSubpath()
        ctx.setFillColor(ear.outerColor)
        ctx.addPath(path)
        ctx.fillPath()

        let innerCenter = CGPoint(
            x: (ear.baseLeft.x + ear.baseRight.x) * 0.5,
            y: (ear.baseLeft.y + ear.baseRight.y) * 0.5
        )
        let innerPath = CGMutablePath()
        innerPath.move(to: lerp(ear.baseLeft, innerCenter, 0.25))
        innerPath.addLine(to: lerp(ear.tip, innerCenter, 0.26))
        innerPath.addLine(to: lerp(ear.baseRight, innerCenter, 0.25))
        innerPath.closeSubpath()
        ctx.setFillColor(ear.innerColor)
        ctx.addPath(innerPath)
        ctx.fillPath()
    }

    static func drawShadedRoundedBody(
        in ctx: CGContext,
        rect: CGRect,
        radius: CGFloat,
        topColor: CGColor,
        bottomColor: CGColor
    ) {
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        if let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [topColor, bottomColor] as CFArray,
            locations: [0, 1]
        ) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: []
            )
        }
        ctx.restoreGState()
    }

    static func drawShadedOval(in ctx: CGContext, rect: CGRect, topColor: CGColor, bottomColor: CGColor) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: rgba(0, 0, 0, 0.18))
        ctx.setFillColor(topColor)
        ctx.fillEllipse(in: rect)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        if let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [topColor, bottomColor] as CFArray,
            locations: [0, 1]
        ) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: []
            )
        }
        ctx.restoreGState()
    }

    static func drawEyeScleraBase(in ctx: CGContext, size: CGSize, eye: CornerPetEyeSpec, tint: CGColor) {
        let rx = CGFloat(eye.radiusX) * size.width * 1.15
        let ry = CGFloat(eye.radiusY) * size.height * 1.15
        let rect = CGRect(
            x: CGFloat(eye.centerX) * size.width - rx,
            y: CGFloat(eye.centerY) * size.height - ry,
            width: rx * 2,
            height: ry * 2
        )
        ctx.setFillColor(tint)
        ctx.fillEllipse(in: rect)
    }

    static func drawCuteNoseAndMouth(
        in ctx: CGContext,
        center: CGPoint,
        noseColor: CGColor,
        strokeColor: CGColor
    ) {
        let noseRect = CGRect(x: center.x - 4.5, y: center.y - 3, width: 9, height: 6.5)
        ctx.setFillColor(noseColor)
        ctx.fillEllipse(in: noseRect)

        ctx.setStrokeColor(strokeColor)
        ctx.setLineWidth(1.5)
        ctx.setLineCap(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: center.x, y: center.y + 3))
        ctx.addQuadCurve(
            to: CGPoint(x: center.x - 6, y: center.y + 6.5),
            control: CGPoint(x: center.x - 2.5, y: center.y + 8)
        )
        ctx.move(to: CGPoint(x: center.x, y: center.y + 3))
        ctx.addQuadCurve(
            to: CGPoint(x: center.x + 6, y: center.y + 6.5),
            control: CGPoint(x: center.x + 2.5, y: center.y + 8)
        )
        ctx.strokePath()
    }

    static func drawPaw(
        in ctx: CGContext,
        center: CGPoint,
        radius: CGSize,
        fill: CGColor,
        padLine: CGColor
    ) {
        let rect = CGRect(
            x: center.x - radius.width,
            y: center.y - radius.height,
            width: radius.width * 2,
            height: radius.height * 2
        )
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3, color: rgba(0, 0, 0, 0.2))
        ctx.setFillColor(fill)
        ctx.fillEllipse(in: rect)
        ctx.restoreGState()

        ctx.setStrokeColor(padLine)
        ctx.setLineWidth(1.1)
        ctx.setLineCap(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: center.x - radius.width * 0.35, y: center.y - radius.height * 0.1))
        ctx.addLine(to: CGPoint(x: center.x - radius.width * 0.35, y: center.y + radius.height * 0.55))
        ctx.move(to: CGPoint(x: center.x + radius.width * 0.35, y: center.y - radius.height * 0.1))
        ctx.addLine(to: CGPoint(x: center.x + radius.width * 0.35, y: center.y + radius.height * 0.55))
        ctx.strokePath()
    }

    static func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    static func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> CGColor {
        CGColor(red: r, green: g, blue: b, alpha: a)
    }
}
