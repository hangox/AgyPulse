import AgyPulseCore
import AppKit
import CoreGraphics

/// 龙舟成员任务胶囊标牌离线纹理 LRU 缓存（消灭每帧 CoreText 排版与字体回退开销，上限 48 条）
@MainActor
final class SwarmBoatCalloutBadgeCache {
    static let shared = SwarmBoatCalloutBadgeCache()

    struct Entry {
        let image: CGImage
        let size: CGSize
        let dotColor: CGColor
        let isBlocked: Bool
    }

    struct Request {
        let label: String
        let workKind: SwarmMemberWorkKind
        let isWorking: Bool
        let isHovered: Bool
        let isDark: Bool
        let petScale: CGFloat
        let backingScale: CGFloat
        let colorSpace: CGColorSpace?
    }

    private struct CacheKey: Hashable {
        let label: String
        let workKind: SwarmMemberWorkKind
        let isWorking: Bool
        let isHovered: Bool
        let isDark: Bool
        let petScaleQuarter: Int
        let backingScaleQuarter: Int
        let colorSpaceName: String
    }

    struct OverflowEntry {
        let image: CGImage
        let size: CGSize
    }

    private struct OverflowCacheKey: Hashable {
        let count: Int
        let isDark: Bool
        let petScaleQuarter: Int
        let backingScaleQuarter: Int
        let colorSpaceName: String
    }

    private let maxEntries = 48
    private var entries: [CacheKey: Entry] = [:]
    private var lruOrder: [CacheKey] = []
    private var overflowEntries: [OverflowCacheKey: OverflowEntry] = [:]

    private init() {}

    func overflowBadge(
        count: Int,
        petScale: CGFloat,
        isDark: Bool,
        backingScale: CGFloat,
        colorSpace: CGColorSpace?
    ) -> OverflowEntry? {
        guard count > 0 else { return nil }
        let ps = max(0.5, petScale)
        let effScale = max(1.0, backingScale)
        let key = OverflowCacheKey(
            count: count,
            isDark: isDark,
            petScaleQuarter: Int((ps * 4.0).rounded()),
            backingScaleQuarter: Int((effScale * 4.0).rounded()),
            colorSpaceName: (colorSpace?.name as String?) ?? "sRGB"
        )
        if let cached = overflowEntries[key] { return cached }
        guard let built = renderOverflowBadge(count: count, ps: ps, isDark: isDark, scale: effScale, colorSpace: colorSpace) else {
            return nil
        }
        if overflowEntries.count >= 16 { overflowEntries.removeAll() }
        overflowEntries[key] = built
        return built
    }

    func badge(for request: Request) -> Entry? {
        let ps = max(0.5, request.petScale)
        let effScale = max(1.0, request.backingScale)
        let csName = (request.colorSpace?.name as String?) ?? "sRGB"
        let key = CacheKey(
            label: request.label,
            workKind: request.workKind,
            isWorking: request.isWorking,
            isHovered: request.isHovered,
            isDark: request.isDark,
            petScaleQuarter: Int((ps * 4.0).rounded()),
            backingScaleQuarter: Int((effScale * 4.0).rounded()),
            colorSpaceName: csName
        )
        if let cached = entries[key] {
            promote(key)
            return cached
        }
        guard let built = renderBadge(for: request, ps: ps, scale: effScale) else {
            return nil
        }
        insert(built, for: key)
        return built
    }

    private func renderBadge(for request: Request, ps: CGFloat, scale: CGFloat) -> Entry? {
        let isBlocked = request.workKind == .blocked
        let defaultHex: UInt32 = request.isDark ? 0x94A3B8 : 0x64748B
        let dotColor = request.isWorking
            ? ComposerStatusBarPetRenderer.boatWorkSemanticColor(for: request.workKind, isDark: request.isDark)
            : PetEmoji3DPalette.cgColor(defaultHex)
        let fgHex: UInt32 = isBlocked
            ? (request.isDark ? 0xFDA4AF : 0xB91C1C)
            : (request.isDark ? 0xEEF3FA : 0x0F172A)
        let fg = NSColor(cgColor: PetEmoji3DPalette.cgColor(fgHex)) ?? .labelColor
        let weight: NSFont.Weight = (request.isWorking || request.isHovered) ? .semibold : .medium
        let attr = NSAttributedString(
            string: request.label,
            attributes: [.font: NSFont.systemFont(ofSize: 8.4 * ps, weight: weight), .foregroundColor: fg]
        )
        let textSize = attr.size()
        let pillW = ceil(textSize.width) + 20.0 * ps
        let pillH = 14.5 * ps
        let pad: CGFloat = 1.0
        let canvasSize = CGSize(width: ceil(pillW + pad * 2.0), height: ceil(pillH + pad * 2.0))
        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: canvasSize, scale: scale, colorSpace: request.colorSpace
        ) else { return nil }

        let rect = CGRect(x: pad, y: pad, width: pillW, height: pillH)
        let path = CGPath(roundedRect: rect, cornerWidth: pillH * 0.5, cornerHeight: pillH * 0.5, transform: nil)
        let fill: CGColor = isBlocked
            ? PetEmoji3DPalette.cgColor(request.isDark ? 0x3D1820 : 0xFEF2F2, alpha: 0.95)
            : PetEmoji3DPalette.cgColor(request.isDark ? 0x141B28 : 0xFFFFFF, alpha: request.isDark ? 0.92 : 0.95)
        let stroke = dotColor.copy(alpha: request.isDark ? 0.62 : 0.50) ?? dotColor

        ctx.setFillColor(fill)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(stroke)
        ctx.setLineWidth(0.9 * ps)
        ctx.addPath(path)
        ctx.strokePath()

        let dotR = 2.1 * ps
        ctx.setFillColor(dotColor)
        ctx.fillEllipse(in: CGRect(x: rect.minX + 7.2 * ps - dotR, y: rect.midY - dotR, width: dotR * 2.0, height: dotR * 2.0))

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        attr.draw(at: NSPoint(x: rect.minX + 12.0 * ps, y: rect.minY + (rect.height - textSize.height) * 0.5 - 0.5))
        NSGraphicsContext.restoreGraphicsState()

        guard let image = ctx.makeImage() else { return nil }
        return Entry(image: image, size: canvasSize, dotColor: dotColor, isBlocked: isBlocked)
    }

    private func renderOverflowBadge(
        count: Int, ps: CGFloat, isDark: Bool, scale: CGFloat, colorSpace: CGColorSpace?
    ) -> OverflowEntry? {
        let fg = NSColor(cgColor: PetEmoji3DPalette.cgColor(isDark ? 0xE6F0FF : 0x2E384D)) ?? .labelColor
        let attr = NSAttributedString(
            string: "+\(count)",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 8.6 * ps, weight: .semibold), .foregroundColor: fg]
        )
        let sz = attr.size()
        let pillW = ceil(sz.width) + 10.0 * ps
        let pillH = 14.5 * ps
        let pad: CGFloat = 1.0
        let canvasSize = CGSize(width: ceil(pillW + pad * 2.0), height: ceil(pillH + pad * 2.0))
        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: canvasSize, scale: scale, colorSpace: colorSpace
        ) else { return nil }
        let rect = CGRect(x: pad, y: pad, width: pillW, height: pillH)
        let path = CGPath(roundedRect: rect, cornerWidth: pillH * 0.5, cornerHeight: pillH * 0.5, transform: nil)
        ctx.setFillColor(PetEmoji3DPalette.cgColor(isDark ? 0x1C2433 : 0xFFFFFF, alpha: 0.88))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(isDark ? 0xFFFFFF : 0x141F33, alpha: 0.16))
        ctx.setLineWidth(0.75 * ps)
        ctx.addPath(path)
        ctx.strokePath()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        attr.draw(at: NSPoint(x: rect.minX + (rect.width - sz.width) * 0.5, y: rect.minY + (rect.height - sz.height) * 0.5 - 0.5))
        NSGraphicsContext.restoreGraphicsState()
        guard let image = ctx.makeImage() else { return nil }
        return OverflowEntry(image: image, size: canvasSize)
    }

    private func promote(_ key: CacheKey) {
        if lruOrder.last == key { return }
        if let idx = lruOrder.firstIndex(of: key) { lruOrder.remove(at: idx) }
        lruOrder.append(key)
    }

    private func insert(_ entry: Entry, for key: CacheKey) {
        entries[key] = entry
        promote(key)
        while lruOrder.count > maxEntries {
            let evicted = lruOrder.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }
}
