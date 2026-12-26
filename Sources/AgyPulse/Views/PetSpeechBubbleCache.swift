import AppKit
import CoreGraphics
import Foundation

/// 预渲染的屋顶萌宠台词气泡 GPU 纹理快照
struct PetSpeechBubbleSprite {
    let image: CGImage
    let size: CGSize
    let bleed: CGFloat
}

/// 屋顶萌宠台词气泡有界 LRU 纹理缓存，避免随宠物移动每帧重跑 CoreText 排版与阴影高斯模糊
@MainActor
final class PetSpeechBubbleCache {
    struct Key: Hashable {
        let text: String
        let isDark: Bool
        let petScaleQuarter: Int
        let backingScaleQuarter: Int
        let colorSpaceName: String
    }

    private let maxEntries = 16
    private var entries: [Key: PetSpeechBubbleSprite] = [:]
    private var lruOrder: [Key] = []

    func sprite(
        text: String,
        isDark: Bool,
        petScale: CGFloat,
        backingScale: CGFloat,
        colorSpace: CGColorSpace
    ) -> PetSpeechBubbleSprite? {
        guard !text.isEmpty else { return nil }
        let ps = max(0.5, petScale)
        let scale = max(1.0, backingScale)
        let key = Key(
            text: text,
            isDark: isDark,
            petScaleQuarter: Int((ps * 4.0).rounded()),
            backingScaleQuarter: Int((scale * 4.0).rounded()),
            colorSpaceName: (colorSpace.name as String?) ?? "sRGB"
        )
        if let hit = entries[key] {
            promoteToMostRecent(key)
            return hit
        }
        guard let rendered = renderSprite(
            text: text, isDark: isDark, ps: ps, scale: scale, colorSpace: colorSpace
        ) else {
            return nil
        }
        entries[key] = rendered
        promoteToMostRecent(key)
        while lruOrder.count > maxEntries {
            let evicted = lruOrder.removeFirst()
            entries.removeValue(forKey: evicted)
        }
        return rendered
    }

    func clear() {
        entries.removeAll()
        lruOrder.removeAll()
    }

    private func promoteToMostRecent(_ key: Key) {
        if lruOrder.last == key { return }
        if let idx = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: idx)
        }
        lruOrder.append(key)
    }

    private func renderSprite(
        text: String,
        isDark: Bool,
        ps: CGFloat,
        scale: CGFloat,
        colorSpace: CGColorSpace
    ) -> PetSpeechBubbleSprite? {
        let textColor = isDark
            ? NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0)
            : NSColor(srgbRed: 0.11, green: 0.13, blue: 0.17, alpha: 1.0)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.0 * ps, weight: .medium),
            .foregroundColor: textColor,
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let textSize = attrStr.size()
        let bubbleW = ceil(textSize.width) + 14.0 * ps
        let bubbleH: CGFloat = 19.0 * ps
        let bleed = ceil(5.0 * ps)
        let canvasSize = CGSize(width: ceil(bubbleW + bleed * 2.0), height: ceil(bubbleH + bleed * 2.0))

        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: canvasSize, scale: scale, colorSpace: colorSpace
        ) else {
            return nil
        }
        let rect = CGRect(x: bleed, y: bleed, width: bubbleW, height: bubbleH)
        let path = CGPath(roundedRect: rect, cornerWidth: 9.5 * ps, cornerHeight: 9.5 * ps, transform: nil)
        let fill = isDark
            ? CGColor(red: 0.13, green: 0.16, blue: 0.22, alpha: 0.94)
            : CGColor(red: 0.99, green: 0.99, blue: 1.0, alpha: 0.96)
        let stroke = isDark
            ? CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.18)
            : CGColor(red: 0.08, green: 0.10, blue: 0.16, alpha: 0.12)
        let shadow = isDark
            ? CGColor(red: 0, green: 0, blue: 0, alpha: 0.42)
            : CGColor(red: 0.08, green: 0.10, blue: 0.16, alpha: 0.14)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1.2 * ps), blur: 3.5 * ps, color: shadow)
        ctx.setFillColor(fill)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(stroke)
        ctx.setLineWidth(0.75 * ps)
        ctx.addPath(path)
        ctx.strokePath()

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let textPoint = NSPoint(x: rect.minX + 7.0 * ps, y: rect.minY + (bubbleH - textSize.height) * 0.5 - 0.5)
        attrStr.draw(at: textPoint)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()

        guard let image = ctx.makeImage() else { return nil }
        return PetSpeechBubbleSprite(image: image, size: canvasSize, bleed: bleed)
    }
}
