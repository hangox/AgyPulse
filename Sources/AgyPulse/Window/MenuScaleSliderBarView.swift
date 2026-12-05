import AgyPulseCore
import AppKit
import Foundation

/// 右键菜单内嵌滑块与悬浮接力微胶囊的统一配置
struct StatusBarScaleSliderConfig {
    let title: String
    let range: ComposerStatusBarScaleSliderRange
    let initialValue: Double
    let isDarkBackdrop: Bool
    let glassIntensity: LiquidGlassIntensity
    let formatPercent: (Double) -> String
    let onPreviewChange: (Double) -> Void
    let onCommit: (Double) -> Void

    init(
        title: String,
        range: ComposerStatusBarScaleSliderRange,
        initialValue: Double,
        isDarkBackdrop: Bool,
        glassIntensity: LiquidGlassIntensity = .clear,
        formatPercent: @escaping (Double) -> String,
        onPreviewChange: @escaping (Double) -> Void,
        onCommit: @escaping (Double) -> Void
    ) {
        self.title = title
        self.range = range
        self.initialValue = initialValue
        self.isDarkBackdrop = isDarkBackdrop
        self.glassIntensity = glassIntensity
        self.formatPercent = formatPercent
        self.onPreviewChange = onPreviewChange
        self.onCommit = onCommit
    }
}

/// 菜单内嵌滑块与悬浮微胶囊共用的原生 Retina 矢量绘制与拖拽视图
@MainActor
final class MenuScaleSliderBarView: NSView {
    static let preferredSize = CGSize(width: 216, height: 52)
    private static let horizontalInset: CGFloat = 14
    private static let trackY: CGFloat = 35
    private static let trackHeight: CGFloat = 4
    private static let knobDiameter: CGFloat = 14

    var config: StatusBarScaleSliderConfig
    let isEmbeddedInMenu: Bool
    private(set) var currentValue: Double
    private(set) var isDragging = false
    var onHandoffToFloatingPreview: ((CGRect, Double) -> Void)?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var intrinsicContentSize: NSSize { Self.preferredSize }

    private var trackRect: CGRect {
        let width = max(40, bounds.width - Self.horizontalInset * 2)
        return CGRect(x: Self.horizontalInset, y: Self.trackY, width: width, height: Self.trackHeight)
    }

    private var showsResetButton: Bool {
        abs(currentValue - config.range.defaultValue) > 0.01
    }

    private var resetButtonRect: CGRect? {
        guard showsResetButton else { return nil }
        let valueWidth = measureValueLabelWidth()
        let pillWidth: CGFloat = 38
        let x = bounds.width - Self.horizontalInset - valueWidth - 6 - pillWidth
        return CGRect(x: max(Self.horizontalInset + 72, x), y: 7, width: pillWidth, height: 15)
    }

    init(config: StatusBarScaleSliderConfig, isEmbeddedInMenu: Bool) {
        self.config = config
        self.isEmbeddedInMenu = isEmbeddedInMenu
        self.currentValue = config.initialValue
        super.init(frame: CGRect(origin: .zero, size: Self.preferredSize))
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从 Interface Builder 初始化")
    }

    func applyConfig(_ next: StatusBarScaleSliderConfig, value: Double) {
        config = next
        currentValue = value
        needsDisplay = true
    }

    func setDraggingVisual(_ active: Bool) {
        guard isDragging != active else { return }
        isDragging = active
        needsDisplay = true
    }

    func updateFromScreenX(_ screenX: CGFloat) {
        guard let win = window else { return }
        let winPt = win.convertPoint(fromScreen: CGPoint(x: screenX, y: win.frame.midY))
        let localPt = convert(winPt, from: nil)
        let next = ComposerStatusBarScaleSliderMath.value(
            forTrackX: localPt.x,
            trackMinX: trackRect.minX,
            trackMaxX: trackRect.maxX,
            range: config.range
        )
        currentValue = next
        needsDisplay = true
        config.onPreviewChange(next)
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if let resetRect = resetButtonRect, resetRect.insetBy(dx: -3, dy: -3).contains(local) {
            currentValue = config.range.defaultValue
            needsDisplay = true
            config.onCommit(currentValue)
            if isEmbeddedInMenu { dismissEnclosingRootMenu() }
            return
        }

        let next = ComposerStatusBarScaleSliderMath.value(
            forTrackX: local.x,
            trackMinX: trackRect.minX,
            trackMaxX: trackRect.maxX,
            range: config.range
        )
        currentValue = next
        setDraggingVisual(true)
        config.onPreviewChange(next)

        if isEmbeddedInMenu {
            let screenRect = window?.convertToScreen(convert(bounds, to: nil))
            dismissEnclosingRootMenu()
            if let screenRect {
                onHandoffToFloatingPreview?(screenRect, next)
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isEmbeddedInMenu, isDragging else { return }
        let local = convert(event.locationInWindow, from: nil)
        let next = ComposerStatusBarScaleSliderMath.value(
            forTrackX: local.x,
            trackMinX: trackRect.minX,
            trackMaxX: trackRect.maxX,
            range: config.range
        )
        currentValue = next
        needsDisplay = true
        config.onPreviewChange(next)
    }

    override func mouseUp(with event: NSEvent) {
        _ = event
        guard !isEmbeddedInMenu, isDragging else { return }
        setDraggingVisual(false)
        config.onCommit(currentValue)
    }

    override func draw(_ dirtyRect: NSRect) {
        _ = dirtyRect
        drawHeaderRow()
        drawSliderTrackAndKnob()
    }

    private func drawHeaderRow() {
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.labelColor,
        ]
        NSAttributedString(string: config.title, attributes: titleAttrs)
            .draw(at: NSPoint(x: Self.horizontalInset, y: 7))

        let pctText = config.formatPercent(currentValue)
        let pctAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: showsResetButton ? NSColor.controlAccentColor : NSColor.secondaryLabelColor,
        ]
        let pctAttrStr = NSAttributedString(string: pctText, attributes: pctAttrs)
        let pctSize = pctAttrStr.size()
        pctAttrStr.draw(at: NSPoint(x: bounds.width - Self.horizontalInset - pctSize.width, y: 7))

        if let resetRect = resetButtonRect {
            let pillPath = NSBezierPath(roundedRect: resetRect, xRadius: 7.5, yRadius: 7.5)
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            pillPath.fill()
            let resetAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
            let resetStr = NSAttributedString(string: "100%", attributes: resetAttrs)
            let rs = resetStr.size()
            resetStr.draw(at: NSPoint(x: resetRect.midX - rs.width * 0.5, y: resetRect.midY - rs.height * 0.5))
        }
    }

    private func drawSliderTrackAndKnob() {
        let track = trackRect
        let radius = track.height * 0.5
        NSColor.labelColor.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()

        let defProgress = ComposerStatusBarScaleSliderMath.normalizedProgress(
            for: config.range.defaultValue, range: config.range
        )
        let defX = track.minX + track.width * defProgress
        NSColor.labelColor.withAlphaComponent(0.28).setFill()
        NSBezierPath(ovalIn: CGRect(x: defX - 1, y: track.maxY + 2.5, width: 2, height: 2)).fill()

        let progress = ComposerStatusBarScaleSliderMath.normalizedProgress(for: currentValue, range: config.range)
        let fillW = max(track.height, track.width * progress)
        let fillRect = CGRect(x: track.minX, y: track.minY, width: fillW, height: track.height)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius).fill()

        let diameter = isDragging ? (Self.knobDiameter + 1.5) : Self.knobDiameter
        let knobX = track.minX + track.width * progress - diameter * 0.5
        let knobY = track.midY - diameter * 0.5
        let knobRect = CGRect(x: knobX, y: knobY, width: diameter, height: diameter)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = isDragging ? 4.0 : 2.5
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: knobRect).fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.black.withAlphaComponent(0.12).setStroke()
        let ring = NSBezierPath(ovalIn: knobRect.insetBy(dx: 0.25, dy: 0.25))
        ring.lineWidth = 0.5
        ring.stroke()
    }

    private func measureValueLabelWidth() -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
        ]
        return ceil(NSAttributedString(string: config.formatPercent(currentValue), attributes: attrs).size().width)
    }

    private func dismissEnclosingRootMenu() {
        var root = enclosingMenuItem?.menu
        while let parent = root?.supermenu {
            root = parent
        }
        root?.cancelTrackingWithoutAnimation()
    }
}
