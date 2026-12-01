import AgyPulseCore
import AppKit
import CoreGraphics

/// 系统原生 Apple Color Emoji 拟态弹跳画风渲染扩展
extension ComposerStatusBarPetRenderer {
    private struct NativeEmojiMotionTransform {
        var tilt: Double = 0
        var offsetY: Double = 0
        var scaleY: Double = 1.0
        var alpha: CGFloat = 1.0
    }

    static func drawNativeEmojiPet(
        in ctx: CGContext,
        state: ComposerStatusBarPetState,
        companion: ComposerStatusBarPetCompanion,
        glyphOverride: String? = nil
    ) {
        let motion = resolveNativeEmojiMotion(pose: state.pose, phase: state.gaitPhase)

        ctx.saveGState()
        ctx.setAlpha(motion.alpha)
        // 原生动物 Emoji 默认朝左，先做水平镜像使其始终面向行进方向
        ctx.scaleBy(x: -1.0, y: motion.scaleY)
        ctx.rotate(by: -motion.tilt)

        let font = NSFont(name: "Apple Color Emoji", size: 21) ?? NSFont.systemFont(ofSize: 21)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let rawGlyph = (glyphOverride?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? (glyphOverride ?? companion.nativeEmojiGlyph)
            : companion.nativeEmojiGlyph
        let glyph = rawGlyph as NSString
        let strSize = glyph.size(withAttributes: attrs)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        glyph.draw(
            at: NSPoint(x: -strSize.width * 0.5, y: 2.5 + motion.offsetY - strSize.height),
            withAttributes: attrs
        )
        NSGraphicsContext.restoreGraphicsState()
        if companion == .chineseZombie && glyphOverride == nil {
            drawNativeEmojiJiangshiAccent(in: ctx, state: state)
        } else if companion == .basketballChick && glyphOverride == nil, (state.activeShot?.elapsed ?? 0) < 0.42 {
            drawNativeEmojiBasketball(in: ctx, state: state)
        }
        ctx.restoreGState()
    }

    private static func drawNativeEmojiBasketball(in ctx: CGContext, state: ComposerStatusBarPetState) {
        ctx.saveGState()
        ctx.scaleBy(x: -1.0, y: 1.0)
        ctx.translateBy(x: state.basketballXOffset, y: -state.basketballY - 5.0)
        ctx.rotate(by: state.basketballSpinAngle)
        let font = NSFont(name: "Apple Color Emoji", size: 11.5) ?? NSFont.systemFont(ofSize: 11.5)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let ball = "🏀" as NSString
        let size = ball.size(withAttributes: attrs)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        ball.draw(at: NSPoint(x: -size.width * 0.5, y: -size.height * 0.5), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    private static func drawNativeEmojiJiangshiAccent(in ctx: CGContext, state: ComposerStatusBarPetState) {
        ctx.saveGState()
        // 外层为 native emoji 做过水平镜像 (-1, 1)，先转回正向坐标系以画在额前
        ctx.scaleBy(x: -1.0, y: 1.0)
        ctx.translateBy(x: 2.0, y: -21.5 - state.talismanDetachedOffsetY)
        let capPath = CGPath(
            roundedRect: CGRect(x: -5.5, y: -1.5, width: 11.0, height: 2.4),
            cornerWidth: 1.1, cornerHeight: 1.1, transform: nil
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0x1E2B48))
        ctx.addPath(capPath)
        ctx.fillPath()
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xEF4444))
        ctx.fillEllipse(in: CGRect(x: -1.6, y: -3.8, width: 3.2, height: 3.2))

        ctx.translateBy(x: 4.0, y: 0.4)
        ctx.rotate(by: state.talismanFlutterAngle)
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFEF08A))
        ctx.fill(CGRect(x: -1.8, y: 0, width: 3.6, height: 6.4))
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xDC2626))
        ctx.fill(CGRect(x: -0.6, y: 1.5, width: 1.2, height: 3.0))
        ctx.restoreGState()
    }

    private static func resolveNativeEmojiMotion(
        pose: ComposerStatusBarPetPose,
        phase p: Double
    ) -> NativeEmojiMotionTransform {
        switch pose {
        case .run:
            return NativeEmojiMotionTransform(tilt: sin(p) * 0.05, offsetY: -abs(sin(p)) * 0.50)
        case .walk:
            return NativeEmojiMotionTransform(tilt: sin(p) * 0.03)
        case .paw:
            return NativeEmojiMotionTransform(tilt: 0.08 + sin(p) * 0.06)
        case .sleep:
            return NativeEmojiMotionTransform(offsetY: 2.0, scaleY: 0.76, alpha: 0.88)
        case .stretch:
            return NativeEmojiMotionTransform(tilt: 0.22, scaleY: 0.84)
        case .compact:
            return NativeEmojiMotionTransform(scaleY: 0.85 + abs(sin(p)) * 0.15)
        case .dragged, .falling, .backflip, .eating, .celebrate, .shooting:
            return resolveInteractiveNativeEmojiMotion(pose: pose, phase: p)
        case .sit, .jump, .frozen:
            return NativeEmojiMotionTransform()
        }
    }

    private static func resolveInteractiveNativeEmojiMotion(
        pose: ComposerStatusBarPetPose,
        phase p: Double
    ) -> NativeEmojiMotionTransform {
        switch pose {
        case .dragged:
            return NativeEmojiMotionTransform(tilt: sin(p) * 0.14, scaleY: 1.06)
        case .falling:
            return NativeEmojiMotionTransform(tilt: 0.16)
        case .backflip:
            return NativeEmojiMotionTransform(scaleY: 0.94)
        case .eating:
            return NativeEmojiMotionTransform(tilt: 0.20 + sin(p) * 0.08, offsetY: 1.0)
        case .celebrate:
            return NativeEmojiMotionTransform(tilt: -0.14 + sin(p * 0.5) * 0.16, offsetY: -1.5, scaleY: 1.04)
        case .shooting:
            return NativeEmojiMotionTransform(tilt: -0.14, offsetY: -1.5, scaleY: 1.04)
        default:
            return NativeEmojiMotionTransform()
        }
    }
}
