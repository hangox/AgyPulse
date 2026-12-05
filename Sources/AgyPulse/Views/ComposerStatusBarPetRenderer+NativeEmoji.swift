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
