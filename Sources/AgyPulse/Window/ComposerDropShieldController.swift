import AgyPulseCore
import AppKit
import QuartzCore

/// 1:1 透明拖拽护盾的视觉形态（默认模式覆盖状态条胶囊，互换模式覆盖输入框卡片）
enum ComposerDropShieldStyle: Equatable {
    case statusBarCapsule(isHovered: Bool)
    case composerCard(isHovered: Bool, title: String, detail: String?)
}

/// 覆盖目标热区的纯 AppKit 1:1 透明拖拽护盾视图（无 NSHostingView，保障 WindowServer 即时命中与接收 CoreDrag）
final class ComposerDropShieldNSView: NSView {
    var isDropArmed = false {
        didSet {
            if !isDropArmed {
                resetInactiveAppearance()
            }
        }
    }

    var onValidateDrag: ((NSPasteboard) -> Bool)?
    var onDragExited: (() -> Void)?
    var onDragEnded: ((Int) -> Void)?
    var onPerformDrop: ((NSPasteboard) -> Bool)?

    private let borderLayer = CAShapeLayer()
    private let badgeContainer = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private var currentStyle: ComposerDropShieldStyle = .statusBarCapsule(isHovered: false)
    private var currentIsDark = true

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor
        borderLayer.fillColor = NSColor.clear.cgColor
        borderLayer.isHidden = true
        layer?.addSublayer(borderLayer)
        configureBadgeSubviews()
        registerForDraggedTypes([.fileURL, .URL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从 Interface Builder 初始化")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isDropArmed, frame.contains(point) else { return nil }
        return self
    }

    override func layout() {
        super.layout()
        updateBorderGeometry()
        updateBadgeLayout()
    }

    func applyStyle(_ style: ComposerDropShieldStyle, isDark: Bool) {
        currentStyle = style
        currentIsDark = isDark
        guard isDropArmed else {
            resetInactiveAppearance()
            return
        }
        let accent = (isDark ? SemanticTokens.accentSpec.dark : SemanticTokens.accentSpec.light).nsColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch style {
        case let .statusBarCapsule(isHovered):
            applyStatusBarCapsuleStyle(accent: accent, isHovered: isHovered)
        case let .composerCard(isHovered, title, detail):
            applyComposerCardStyle(accent: accent, isHovered: isHovered, title: title, detail: detail, isDark: isDark)
        }
        CATransaction.commit()
        needsLayout = true
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard isDropArmed, onValidateDrag?(sender.draggingPasteboard) == true else { return [] }
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard isDropArmed, onValidateDrag?(sender.draggingPasteboard) == true else { return [] }
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        _ = sender
        onDragExited?()
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        onDragEnded?(sender.draggingPasteboard.changeCount)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        isDropArmed && onValidateDrag?(sender.draggingPasteboard) == true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onPerformDrop?(sender.draggingPasteboard) ?? false
    }

    private func configureBadgeSubviews() {
        badgeContainer.wantsLayer = true
        badgeContainer.layer?.cornerRadius = 11
        badgeContainer.layer?.borderWidth = 0.75
        badgeContainer.isHidden = true
        badgeLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        badgeLabel.lineBreakMode = .byTruncatingMiddle
        badgeLabel.maximumNumberOfLines = 1
        badgeLabel.alignment = .center
        badgeContainer.addSubview(badgeLabel)
        addSubview(badgeContainer)
    }

    private func resetInactiveAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = NSColor.clear.cgColor
        borderLayer.isHidden = true
        CATransaction.commit()
        badgeContainer.isHidden = true
    }

    private func applyStatusBarCapsuleStyle(accent: NSColor, isHovered: Bool) {
        layer?.cornerRadius = min(bounds.height * 0.5, 18)
        // 高于 WindowServer 0.05 透明穿透阈值，确保 1:1 护盾接管 CoreDrag 且不遮挡底部状态条文字
        layer?.backgroundColor = accent.withAlphaComponent(isHovered ? 0.08 : 0.06).cgColor
        borderLayer.isHidden = true
        badgeContainer.isHidden = true
    }

    private func applyComposerCardStyle(
        accent: NSColor,
        isHovered: Bool,
        title: String,
        detail: String?,
        isDark: Bool
    ) {
        layer?.cornerRadius = 14
        layer?.backgroundColor = accent.withAlphaComponent(isHovered ? 0.18 : 0.08).cgColor
        borderLayer.isHidden = false
        borderLayer.lineWidth = isHovered ? 2.2 : 1.8
        borderLayer.lineDashPattern = isHovered ? nil : [6, 4]
        let strokeAlpha: CGFloat = isHovered ? (isDark ? 0.92 : 0.80) : (isDark ? 0.55 : 0.45)
        borderLayer.strokeColor = accent.withAlphaComponent(strokeAlpha).cgColor

        let text = detail.map { $0.isEmpty ? title : "\(title) · \($0)" } ?? title
        badgeLabel.stringValue = text
        badgeLabel.textColor = isDark
            ? NSColor.white.withAlphaComponent(isHovered ? 0.96 : 0.88)
            : NSColor.black.withAlphaComponent(isHovered ? 0.90 : 0.78)
        let badgeBg = isDark
            ? NSColor(srgbRed: 0.10, green: 0.13, blue: 0.18, alpha: isHovered ? 0.88 : 0.74)
            : NSColor(srgbRed: 0.97, green: 0.98, blue: 1.0, alpha: isHovered ? 0.92 : 0.80)
        badgeContainer.layer?.backgroundColor = badgeBg.cgColor
        badgeContainer.layer?.borderColor = accent.withAlphaComponent(isHovered ? 0.55 : 0.30).cgColor
        badgeContainer.isHidden = false
        updateBorderGeometry()
        updateBadgeLayout()
    }

    private func updateBorderGeometry() {
        let insetRect = bounds.insetBy(dx: 1.5, dy: 1.5)
        guard insetRect.width > 2, insetRect.height > 2 else {
            borderLayer.path = nil
            return
        }
        let radius = min(14.0, min(insetRect.width, insetRect.height) * 0.35)
        borderLayer.frame = bounds
        borderLayer.path = CGPath(roundedRect: insetRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    private func updateBadgeLayout() {
        guard !badgeContainer.isHidden, bounds.width > 40, bounds.height > 28 else { return }
        let maxBadgeWidth = max(40, bounds.width - 24)
        let measured = badgeLabel.sizeThatFits(NSSize(width: maxBadgeWidth - 20, height: 22))
        let badgeWidth = min(maxBadgeWidth, ceil(measured.width) + 22)
        let badgeHeight = min(max(22, bounds.height - 12), 26)
        badgeContainer.frame = CGRect(
            x: round((bounds.width - badgeWidth) * 0.5),
            y: round((bounds.height - badgeHeight) * 0.5),
            width: badgeWidth,
            height: badgeHeight
        )
        let labelHeight = min(badgeHeight - 4, ceil(measured.height))
        badgeLabel.frame = CGRect(
            x: 10,
            y: round((badgeHeight - labelHeight) * 0.5),
            width: max(16, badgeWidth - 20),
            height: labelHeight
        )
    }
}

/// 1:1 预热透明拖拽护盾独立伴随窗控制器（外部文件拖拽开始瞬间即 Pre-arm，平时彻底隐藏穿透）
@MainActor
final class ComposerDropShieldController {
    var onValidateDrag: ((NSPasteboard) -> Bool)? {
        didSet { shieldView?.onValidateDrag = onValidateDrag }
    }
    var onDragExited: (() -> Void)? {
        didSet { shieldView?.onDragExited = onDragExited }
    }
    var onDragEnded: ((Int) -> Void)? {
        didSet { shieldView?.onDragEnded = onDragEnded }
    }
    var onPerformDrop: ((NSPasteboard) -> Bool)? {
        didSet { shieldView?.onPerformDrop = onPerformDrop }
    }

    var activeWindowNumber: Int? {
        guard let panel, panel.isVisible, panel.windowNumber > 0 else { return nil }
        return panel.windowNumber
    }

    private var panel: FloatingCompanionPanel?
    private var shieldView: ComposerDropShieldNSView?
    private var lastFrame: CGRect = .zero

    /// 初始化阶段预先创建伴随窗并向 WindowServer 注册 CoreDrag，消除首次拖拽时的冷启动延迟
    func prewarmIfNeeded() {
        let initial = CGRect(x: 0, y: 0, width: 120, height: 36)
        let created = ensurePanel(initialFrame: initial)
        created.ignoresMouseEvents = true
        if created.isVisible {
            created.orderOut(nil)
        }
    }

    /// 精确覆盖目标热区并立即提交帧缓冲到 WindowServer，避免首帧穿透底层宿主
    func presentAndArm(
        frameCocoa: CGRect,
        isDark: Bool,
        style: ComposerDropShieldStyle,
        elevationMode: CompanionWindowElevationMode,
        hostWindowID: Int?
    ) {
        guard frameCocoa.width > 8, frameCocoa.height > 8 else {
            disarmAndHide()
            return
        }
        let targetPanel = ensurePanel(initialFrame: frameCocoa)
        guard let shieldView else { return }
        let wasVisible = targetPanel.isVisible
        let frameChanged = hypot(lastFrame.minX - frameCocoa.minX, lastFrame.minY - frameCocoa.minY) > 0.5
            || abs(lastFrame.width - frameCocoa.width) > 0.5
            || abs(lastFrame.height - frameCocoa.height) > 0.5
        if frameChanged || !wasVisible {
            lastFrame = frameCocoa
            targetPanel.applyManagedFrame(frameCocoa, display: true)
            shieldView.frame = CGRect(origin: .zero, size: frameCocoa.size)
        }
        shieldView.isDropArmed = true
        shieldView.applyStyle(style, isDark: isDark)
        shieldView.layoutSubtreeIfNeeded()
        targetPanel.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        let targetLevel = FloatingCompanionPanel.windowLevel(for: elevationMode)
        let levelChanged = targetPanel.level != targetLevel
        if levelChanged {
            targetPanel.level = targetLevel
        }
        targetPanel.ignoresMouseEvents = false
        if !wasVisible || levelChanged || elevationMode == .attachedNormal {
            targetPanel.orderForCompanionMode(elevationMode, hostWindowID: hostWindowID)
        }
        if !wasVisible {
            CATransaction.flush()
        }
    }

    /// 解除护盾接收并立即隐藏（恢复宿主原生拖放与正常点击穿透）
    func disarmAndHide() {
        shieldView?.isDropArmed = false
        guard let panel else { return }
        panel.ignoresMouseEvents = true
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }

    /// 销毁护盾伴随窗与全部回调闭包
    func tearDown() {
        disarmAndHide()
        onValidateDrag = nil
        onDragExited = nil
        onDragEnded = nil
        onPerformDrop = nil
        shieldView = nil
        panel?.contentView = nil
        panel?.close()
        panel = nil
        lastFrame = .zero
    }

    private func ensurePanel(initialFrame: CGRect) -> FloatingCompanionPanel {
        if let existing = panel {
            return existing
        }
        let createdPanel = FloatingCompanionPanel(contentRect: initialFrame)
        let createdView = ComposerDropShieldNSView(frame: CGRect(origin: .zero, size: initialFrame.size))
        createdView.onValidateDrag = onValidateDrag
        createdView.onDragExited = onDragExited
        createdView.onDragEnded = onDragEnded
        createdView.onPerformDrop = onPerformDrop
        createdPanel.contentView = createdView
        panel = createdPanel
        shieldView = createdView
        return createdPanel
    }
}
