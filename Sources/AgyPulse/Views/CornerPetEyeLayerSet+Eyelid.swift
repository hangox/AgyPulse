import AgyPulseCore
import AppKit
import QuartzCore

/// CornerPetEyeLayerSet 的物理 3D 渐变上下眼睑路径、软羽化遮罩与颜色工具扩展
extension CornerPetEyeLayerSet {
    func applyEyelidColors(eyelidColorHex: String) {
        let base = CornerPetColorTools.cgColor(
            fromHex: eyelidColorHex,
            fallback: NSColor.systemOrange.cgColor
        )
        outerUpperGradientLayer.colors = [
            CornerPetColorTools.scaledColor(base, multiplier: 0.88),
            CornerPetColorTools.scaledColor(base, multiplier: 0.98),
            CornerPetColorTools.scaledColor(base, multiplier: 0.85),
        ]
        outerUpperGradientLayer.locations = [0.0, 0.55, 1.0]

        outerLowerGradientLayer.colors = [
            CornerPetColorTools.scaledColor(base, multiplier: 0.90),
            CornerPetColorTools.scaledColor(base, multiplier: 0.99),
            CornerPetColorTools.scaledColor(base, multiplier: 0.92),
        ]
        outerLowerGradientLayer.locations = [0.0, 0.40, 1.0]

        lashArcLayer.strokeColor = CornerPetColorTools.lashColor(forBaseEyelid: base)
    }

    func updateOuterEyelid(closure: Double, style: CornerPetEyelidStyle) {
        let clamped = min(max(closure, 0.0), 1.0)
        if abs(lastOuterClosure - clamped) <= 0.002 && lastOuterEyelidStyle == style {
            return
        }
        lastOuterClosure = clamped
        lastOuterEyelidStyle = style

        let outerBounds = eyelidOuterLayer.bounds
        guard outerBounds.width > 1, outerBounds.height > 1, clamped > 0.02 else {
            eyelidOuterLayer.applyOpacity(0)
            outerUpperGradientLayer.applyHidden(true)
            outerLowerGradientLayer.applyHidden(true)
            lashArcLayer.applyHidden(true)
            return
        }

        eyelidOuterLayer.applyOpacity(1.0)
        outerUpperGradientLayer.applyHidden(false)
        outerLowerGradientLayer.applyHidden(false)

        let innerRect = (outerInnerEyeRect.width > 1 && outerInnerEyeRect.height > 1)
            ? outerInnerEyeRect
            : outerBounds.insetBy(dx: outerBounds.width * 0.14, dy: outerBounds.height * 0.14)

        switch style {
        case .happyArc:
            applyHappySquintLids(closure: CGFloat(clamped), outerSize: outerBounds.size, innerRect: innerRect)
        case .naturalBlink:
            applyNormalBlinkLids(closure: CGFloat(clamped), outerSize: outerBounds.size, innerRect: innerRect)
        case .flatDeadpan:
            applyFlatDeadpanLids(closure: CGFloat(clamped), outerSize: outerBounds.size, innerRect: innerRect)
        }
    }

    private func applyNormalBlinkLids(closure: CGFloat, outerSize: CGSize, innerRect: CGRect) {
        let t = min(max(closure, 0.0), 1.0)
        let overlap: CGFloat = 1.1 * t

        let upperStartY = innerRect.minY - innerRect.height * 0.08
        let upperClosedY = innerRect.minY + innerRect.height * 0.60
        let upperEdgeY = upperStartY + (upperClosedY - upperStartY) * t + overlap
        let upperCtrlY = upperEdgeY + innerRect.height * (0.14 + 0.04 * t)
        outerUpperEyelidLayer.path = makeLidShapePath(
            outerSize: outerSize,
            innerRect: innerRect,
            edgeY: upperEdgeY,
            ctrlY: upperCtrlY,
            isUpper: true
        )

        let lowerStartY = innerRect.maxY + innerRect.height * 0.08
        let lowerEdgeY = lowerStartY + (upperClosedY - lowerStartY) * t - overlap
        let lowerCtrlY = lowerEdgeY + innerRect.height * (0.04 + 0.14 * t)
        outerLowerEyelidLayer.path = makeLidShapePath(
            outerSize: outerSize,
            innerRect: innerRect,
            edgeY: lowerEdgeY,
            ctrlY: lowerCtrlY,
            isUpper: false
        )

        lashArcLayer.path = makeLashArcPath(
            innerRect: innerRect,
            endY: upperEdgeY - overlap,
            ctrlY: upperCtrlY - overlap
        )
        lashArcLayer.lineWidth = max(1.15, innerRect.width * (0.062 + 0.032 * t))
        lashArcLayer.applyOpacity(Float(min(1.0, t * 1.35)))
        lashArcLayer.applyHidden(t <= 0.05)
    }

    private func applyHappySquintLids(closure: CGFloat, outerSize: CGSize, innerRect: CGRect) {
        let t = min(max(closure, 0.0), 1.0)
        let overlap: CGFloat = 1.2 * t
        // 二次贝塞尔中点 y = 0.5 * endY + 0.5 * ctrlY：两端 0.62h、ctrlY 0.06h 可使中顶拱至 0.34h
        let endTargetY = innerRect.minY + innerRect.height * 0.62
        let ctrlTargetY = innerRect.minY + innerRect.height * 0.06

        let upperStartY = -0.05 * outerSize.height
        let upperEdgeY = upperStartY + (endTargetY - upperStartY) * t + overlap
        let upperCtrlY = upperStartY + (ctrlTargetY - upperStartY) * t + overlap
        outerUpperEyelidLayer.path = makeLidShapePath(
            outerSize: outerSize,
            innerRect: innerRect,
            edgeY: upperEdgeY,
            ctrlY: upperCtrlY,
            isUpper: true
        )

        let lowerStartY = outerSize.height * 1.05
        let lowerEdgeY = lowerStartY + (endTargetY - lowerStartY) * t - overlap
        let lowerCtrlY = lowerStartY + (ctrlTargetY - lowerStartY) * t - overlap
        outerLowerEyelidLayer.path = makeLidShapePath(
            outerSize: outerSize,
            innerRect: innerRect,
            edgeY: lowerEdgeY,
            ctrlY: lowerCtrlY,
            isUpper: false
        )

        lashArcLayer.path = makeLashArcPath(
            innerRect: innerRect,
            endY: upperEdgeY - overlap,
            ctrlY: upperCtrlY - overlap
        )
        lashArcLayer.lineWidth = max(1.6, innerRect.width * 0.125)
        lashArcLayer.applyOpacity(Float(min(1.0, t * 1.35)))
        lashArcLayer.applyHidden(t <= 0.05)
    }

    private func applyFlatDeadpanLids(closure: CGFloat, outerSize: CGSize, innerRect: CGRect) {
        let t = min(max(closure, 0.0), 1.0)
        let closedY = innerRect.minY + innerRect.height * 0.56
        let upperStartY = innerRect.minY - innerRect.height * 0.10

        if t < 0.85 {
            // 厌世半眯态：仅上眼皮水平平直压下，不遮下方翻上去的眼球
            let upperEdgeY = upperStartY + (closedY - upperStartY) * t
            outerUpperEyelidLayer.path = makeLidShapePath(
                outerSize: outerSize,
                innerRect: innerRect,
                edgeY: upperEdgeY,
                ctrlY: upperEdgeY,
                isUpper: true
            )
            outerLowerGradientLayer.applyHidden(true)
            lashArcLayer.path = makeLashArcPath(
                innerRect: innerRect,
                endY: upperEdgeY,
                ctrlY: upperEdgeY
            )
        } else {
            // 一字平眼闭合态（— —）：上下平直合拢
            let overlap: CGFloat = 1.2 * t
            outerUpperEyelidLayer.path = makeLidShapePath(
                outerSize: outerSize,
                innerRect: innerRect,
                edgeY: closedY + overlap,
                ctrlY: closedY + overlap,
                isUpper: true
            )
            outerLowerEyelidLayer.path = makeLidShapePath(
                outerSize: outerSize,
                innerRect: innerRect,
                edgeY: closedY - overlap,
                ctrlY: closedY - overlap,
                isUpper: false
            )
            lashArcLayer.path = makeLashArcPath(
                innerRect: innerRect,
                endY: closedY,
                ctrlY: closedY
            )
        }
        lashArcLayer.lineWidth = max(1.4, innerRect.width * 0.105)
        lashArcLayer.applyOpacity(Float(min(1.0, t * 1.4)))
        lashArcLayer.applyHidden(t <= 0.05)
    }

    private func makeLidShapePath(
        outerSize: CGSize,
        innerRect: CGRect,
        edgeY: CGFloat,
        ctrlY: CGFloat,
        isUpper: Bool
    ) -> CGPath {
        let path = CGMutablePath()
        let spanStartX = innerRect.minX + innerRect.width * 0.04
        let spanEndX = innerRect.maxX - innerRect.width * 0.04
        let boundaryY: CGFloat = isUpper ? -2 : outerSize.height + 2
        path.move(to: CGPoint(x: -2, y: boundaryY))
        path.addLine(to: CGPoint(x: outerSize.width + 2, y: boundaryY))
        path.addLine(to: CGPoint(x: outerSize.width + 2, y: edgeY))
        path.addLine(to: CGPoint(x: spanEndX, y: edgeY))
        path.addQuadCurve(
            to: CGPoint(x: spanStartX, y: edgeY),
            control: CGPoint(x: innerRect.midX, y: ctrlY)
        )
        path.addLine(to: CGPoint(x: -2, y: edgeY))
        path.closeSubpath()
        return path
    }

    private func makeLashArcPath(innerRect: CGRect, endY: CGFloat, ctrlY: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let startX = innerRect.minX + innerRect.width * 0.04
        let endX = innerRect.maxX - innerRect.width * 0.04
        path.move(to: CGPoint(x: startX, y: endY))
        path.addQuadCurve(
            to: CGPoint(x: endX, y: endY),
            control: CGPoint(x: innerRect.midX, y: ctrlY)
        )
        return path
    }
}

/// 窗口右上角萌宠 Hex 颜色解析、睫毛色自适应与羽化遮罩生成工具
enum CornerPetColorTools {
    static let sharedEyelidFeatherMask: CGImage? = makeEyelidFeatherMaskImage(size: 128)

    static func cgColor(fromHex hex: String, fallback: CGColor) -> CGColor {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else { return fallback }
        switch cleaned.count {
        case 6:
            let r = CGFloat((value >> 16) & 0xFF) / 255.0
            let g = CGFloat((value >> 8) & 0xFF) / 255.0
            let b = CGFloat(value & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0).cgColor
        case 8:
            let r = CGFloat((value >> 24) & 0xFF) / 255.0
            let g = CGFloat((value >> 16) & 0xFF) / 255.0
            let b = CGFloat((value >> 8) & 0xFF) / 255.0
            let a = CGFloat(value & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: a).cgColor
        default:
            return fallback
        }
    }

    static func scaledColor(_ color: CGColor, multiplier: CGFloat) -> CGColor {
        guard let srgb = NSColor(cgColor: color)?.usingColorSpace(.sRGB) else {
            return color
        }
        let r = min(max(srgb.redComponent * multiplier, 0.0), 1.0)
        let g = min(max(srgb.greenComponent * multiplier, 0.0), 1.0)
        let b = min(max(srgb.blueComponent * multiplier, 0.0), 1.0)
        return NSColor(srgbRed: r, green: g, blue: b, alpha: srgb.alphaComponent).cgColor
    }

    static func lashColor(forBaseEyelid base: CGColor) -> CGColor {
        guard let srgb = NSColor(cgColor: base)?.usingColorSpace(.sRGB) else {
            return cgColor(fromHex: "#3B1E0B", fallback: NSColor.brown.cgColor)
        }
        let luminance = 0.299 * srgb.redComponent + 0.587 * srgb.greenComponent + 0.114 * srgb.blueComponent
        let hex = luminance < 0.32 ? "#16110F" : "#3B1E0B"
        return cgColor(fromHex: hex, fallback: NSColor.brown.cgColor)
    }

    private static func makeEyelidFeatherMaskImage(size: Int) -> CGImage? {
        guard size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        let solidRadius: Double = 0.74
        for y in 0..<size {
            let ny = (Double(y) + 0.5) / Double(size) * 2.0 - 1.0
            for x in 0..<size {
                let nx = (Double(x) + 0.5) / Double(size) * 2.0 - 1.0
                let dist = sqrt(nx * nx + ny * ny)
                let alpha: UInt8
                if dist <= solidRadius {
                    alpha = 255
                } else if dist >= 1.0 {
                    alpha = 0
                } else {
                    let u = (dist - solidRadius) / (1.0 - solidRadius)
                    let fade = 0.5 * (1.0 + cos(.pi * u))
                    alpha = UInt8(min(255.0, max(0.0, (fade * 255.0).rounded())))
                }
                let offset = (y * size + x) * 4
                bytes[offset] = alpha
                bytes[offset + 1] = alpha
                bytes[offset + 2] = alpha
                bytes[offset + 3] = alpha
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)
        guard let provider else { return nil }
        return CGImage(
            width: size,
            height: size,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: size * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}
