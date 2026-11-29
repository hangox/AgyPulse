import AgyPulseCore
import AppKit
import SwiftUI

/// 可直接拖拽进「系统设置」列表的原生 `.app` 图标卡片（支持非激活态首击即拖）
struct DraggableAppBundleTileView: View {
    private static let cardSize = CGSize(width: 124, height: 108)
    private static let iconSize: CGFloat = 58
    private static let cornerRadius: CGFloat = 16

    let dragTarget: AppBundleDragTarget
    var onDragStarted: (() -> Void)?
    var onDragEnded: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false
    @State private var isPressed = false
    @State private var isDraggingOut = false

    private var isDraggable: Bool {
        dragTarget.bundleURL != nil
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let activeHighlight = isDraggable && (isHovered || isDraggingOut)
        let cardFill = isDark
            ? SemanticTokens.bgCardSpec.dark.color.opacity(activeHighlight ? 0.94 : 0.74)
            : Color.white.opacity(activeHighlight ? 0.98 : 0.88)
        let borderColor = activeHighlight
            ? SemanticTokens.accentSpec.color
            : (isDark ? Color.white.opacity(0.14) : Color.primary.opacity(0.10))

        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: resolvedAppIcon())
                    .resizable()
                    .interpolation(.high)
                    .frame(width: Self.iconSize, height: Self.iconSize)
                    .saturation(isDraggable ? 1.0 : 0.2)
                    .opacity(isDraggable ? (isDraggingOut ? 0.65 : 1.0) : 0.5)

                if isDraggable {
                    Image(systemName: "arrow.up.right.square.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SemanticTokens.accentSpec.color)
                        .background(
                            Circle()
                                .fill(isDark ? SemanticTokens.bgCardSpec.dark.color : Color.white)
                                .padding(1)
                        )
                        .offset(x: 4, y: -3)
                        .opacity(activeHighlight ? 1.0 : 0.78)
                }
            }

            VStack(spacing: 1) {
                Text(dragTarget.displayName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isDraggable ? .primary : .secondary)
                    .lineLimit(1)

                Text(isDraggable ? L10n.tr("按住拖走", en: "Hold & Drag") : L10n.tr("需 .app 运行", en: "Requires .app"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(activeHighlight ? SemanticTokens.accentSpec.color : .secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: Self.cardSize.width, height: Self.cardSize.height)
        .background(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .fill(cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(borderColor, lineWidth: activeHighlight ? 1.5 : 1)
        )
        .shadow(
            color: Color.black.opacity(isDark ? 0.28 : 0.08),
            radius: activeHighlight ? 10 : 5,
            x: 0,
            y: activeHighlight ? 4 : 2
        )
        .scaleEffect(isPressed ? 0.96 : (activeHighlight ? 1.03 : 1.0))
        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isHovered)
        .animation(.spring(response: 0.2, dampingFraction: 0.8), value: isPressed)
        .animation(.easeOut(duration: 0.16), value: isDraggingOut)
        .overlay {
            DraggableAppBundleOverlayRepresentable(
                bundleURL: dragTarget.bundleURL,
                onHoverChanged: { hovering in
                    isHovered = hovering
                },
                onPressChanged: { pressing in
                    isPressed = pressing
                },
                onDragStarted: {
                    isDraggingOut = true
                    onDragStarted?()
                },
                onDragEnded: {
                    isDraggingOut = false
                    onDragEnded?()
                }
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            isDraggable
                ? L10n.tr("可拖拽的 \(dragTarget.displayName) 图标", en: "Draggable \(dragTarget.displayName) icon")
                : L10n.tr("\(dragTarget.displayName) 暂不可拖拽", en: "\(dragTarget.displayName) cannot be dragged")
        )
    }

    private func resolvedAppIcon() -> NSImage {
        if let url = dragTarget.bundleURL {
            let fileIcon = NSWorkspace.shared.icon(forFile: url.path)
            if fileIcon.size != .zero {
                return fileIcon
            }
        }
        if let appIcon = NSApp?.applicationIconImage, appIcon.size != .zero {
            return appIcon
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }
}

/// 将原生的 NSDraggingSource 能力桥接到 SwiftUI 卡片上的透明交互层
private struct DraggableAppBundleOverlayRepresentable: NSViewRepresentable {
    let bundleURL: URL?
    let onHoverChanged: (Bool) -> Void
    let onPressChanged: (Bool) -> Void
    let onDragStarted: () -> Void
    let onDragEnded: () -> Void

    func makeNSView(context: Context) -> DraggableAppIconNSView {
        let view = DraggableAppIconNSView()
        syncCallbacks(to: view)
        return view
    }

    func updateNSView(_ nsView: DraggableAppIconNSView, context: Context) {
        let urlChanged = nsView.bundleURL != bundleURL
        syncCallbacks(to: nsView)
        if urlChanged {
            nsView.window?.invalidateCursorRects(for: nsView)
        }
    }

    private func syncCallbacks(to view: DraggableAppIconNSView) {
        view.bundleURL = bundleURL
        view.onHoverChanged = onHoverChanged
        view.onPressChanged = onPressChanged
        view.onDragStarted = onDragStarted
        view.onDragEnded = onDragEnded
    }
}

/// 承载跨进程 `.app` 文件 URL 拖拽会话的 AppKit NSView（禁止误拖窗口，支持未激活首击即拖）
private final class DraggableAppIconNSView: NSView, NSDraggingSource {
    var bundleURL: URL?
    var onHoverChanged: ((Bool) -> Void)?
    var onPressChanged: ((Bool) -> Void)?
    var onDragStarted: (() -> Void)?
    var onDragEnded: (() -> Void)?

    private var mouseDownLocation: NSPoint?
    private var didBeginDragging = false
    private var hoverTrackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool {
        false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if bundleURL != nil {
            addCursorRect(bounds, cursor: .openHand)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard bundleURL != nil else { return }
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        guard bundleURL != nil else { return }
        mouseDownLocation = convert(event.locationInWindow, from: nil)
        didBeginDragging = false
        onPressChanged?(true)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownLocation = nil
        didBeginDragging = false
        onPressChanged?(false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let url = bundleURL, !didBeginDragging else { return }
        let currentLocation = convert(event.locationInWindow, from: nil)
        let origin = mouseDownLocation ?? currentLocation
        let distance = hypot(currentLocation.x - origin.x, currentLocation.y - origin.y)
        guard distance >= 3 else { return }

        didBeginDragging = true
        onPressChanged?(false)
        onDragStarted?()

        let dragItem = NSDraggingItem(pasteboardWriter: url as NSURL)
        let dragImage = NSWorkspace.shared.icon(forFile: url.path)
        let iconSize: CGFloat = 64
        dragImage.size = NSSize(width: iconSize, height: iconSize)
        let dragRect = NSRect(
            x: (bounds.width - iconSize) / 2,
            y: (bounds.height - iconSize) / 2,
            width: iconSize,
            height: iconSize
        )
        dragItem.setDraggingFrame(dragRect, contents: dragImage)

        beginDraggingSession(with: [dragItem], event: event, source: self)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link] : []
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        didBeginDragging = false
        mouseDownLocation = nil
        onDragEnded?()
    }
}
