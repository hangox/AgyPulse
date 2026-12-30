import Foundation

/// 抽屉与告警共用固定展开包络，切页只更新命中区。顶部空间不足时胶囊暂时下移，收起即归位。
public enum UnifiedBarGeometry {
    /// 统一抽屉允许的最大高度（实际仍受宿主窗口与屏幕安全区自动钳制）
    public static let maxDrawerHeight: CGFloat = CGFloat(DropletDisplayPreferences.maxUnifiedDrawerHeight)
    /// 浮卡与单壳融合模式专属紧凑包络高度上限（薄态↔展开态↔融回态全程共享同一窗口尺寸）
    public static let maxPopupEnvelopeHeight: CGFloat = 188

    public static func layout(
        base: ComposerStatusBarLayout,
        safe: CGRect,
        compact: Bool,
        height: CGFloat,
        reserve: Bool,
        fusedWithBar: Bool = false,
        maxReservedHeight: CGFloat? = nil
    ) -> (layout: ComposerStatusBarLayout, card: CGRect?) {
        guard reserve else { return (base, nil) }
        let bleed = ComposerStatusBarLayoutCalculator.panelShadowBleed
        let gap: CGFloat = fusedWithBar ? 0 : 8
        let topInset: CGFloat = fusedWithBar ? 8 : 16
        var bar = base.barFrameCocoa
        let width = fusedWithBar
            ? bar.width
            : min(max(0, safe.width - 16), compact ? 520 : max(340, bar.width))
        let maxHeight = min(
            maxReservedHeight ?? Self.maxDrawerHeight,
            max(0, safe.height - bar.height - (fusedWithBar ? 16 : 24))
        )
        if compact { bar.origin.y = min(bar.minY, safe.maxY - min(height, maxHeight) - topInset - bar.height) }
        let x = fusedWithBar
            ? bar.minX
            : min(max(bar.midX - width / 2, safe.minX + 8), safe.maxX - 8 - width)
        let room = max(0, min(maxHeight, safe.maxY - bar.maxY - topInset))
        let roof = CGRect(x: x, y: bar.maxY + gap, width: width, height: room)
        let envelope = base.panelEnvelopeFrame.offsetBy(dx: 0, dy: bar.minY - base.barFrameCocoa.minY)
            .union(roof.insetBy(dx: -bleed, dy: -bleed))
        let local = bar.offsetBy(dx: -envelope.minX, dy: -envelope.minY)
        let delta = local.minX - base.barRectInPanel.minX
        let card = CGRect(x: x - envelope.minX, y: local.maxY + gap, width: width, height: min(height, room))
        let interactiveRects = fusedWithBar
            ? [local]
            : base.interactiveRectsInPanel.map { $0.offsetBy(dx: delta, dy: 0) }
        let layout = ComposerStatusBarLayout(
            barFrameCocoa: bar, panelEnvelopeFrame: envelope, barRectInPanel: local,
            availableWidth: base.availableWidth, splitGap: base.splitGap,
            interactiveRectsInPanel: interactiveRects,
            verticalAvoidanceOffset: base.verticalAvoidanceOffset
        )
        return (layout, card.isEmpty ? nil : card)
    }
}
