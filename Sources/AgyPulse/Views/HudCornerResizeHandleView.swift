import AgyPulseCore
import AppKit
import SwiftUI

/// 展开大浮窗外角等比缩放交互回调集（控制构造参数数量不超过 Lint 限制）
struct HudCornerResizeCallbacks {
    let onBeginResize: () -> Void
    let onUpdateResize: (Double, CGPoint) -> Void
    let onEndResize: () -> Void
    let onResetScale: () -> Void
}

/// 展开大浮窗远离水滴外角的等比缩放手柄（静息极淡微弧提示，悬停由后台跟踪高亮为晴海蓝并显示倍率微胶囊，双击还原 100%）
struct HudCornerResizeHandleView: View {
    let direction: HUDExpandDirection
    let isDarkBackdrop: Bool
    let currentScale: Double
    var isExternallyHovered: Bool = false
    let callbacks: HudCornerResizeCallbacks

    @State private var isHovering = false
    @State private var isResizing = false
    @State private var dragStartMouseScreenPoint: CGPoint?
    @State private var dragStartScale: Double?

    var body: some View {
        let isActive = isExternallyHovered || isHovering || isResizing
        let hitSize = FloatingPointerPassthroughPolicy.cornerResizeHitSize(for: direction)
        let restingColor = isDarkBackdrop ? Color.white.opacity(0.20) : Color.black.opacity(0.16)
        let strokeColor = isActive
            ? arcStrokeColor.opacity(isResizing ? 0.94 : 0.90)
            : restingColor
        let lineWidth: CGFloat = isActive ? (isResizing ? 2.4 : 2.1) : 1.35

        ZStack(alignment: cornerAlignment) {
            Color.clear
            Color.clear
                .frame(width: hitSize, height: hitSize)
                .contentShape(Rectangle())
                .overlay(alignment: cornerAlignment) {
                    ZStack(alignment: cornerAlignment) {
                        CornerArcShape(direction: direction)
                            .stroke(
                                strokeColor,
                                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                            )
                            .frame(width: 22, height: 22)

                        if isActive {
                            scaleReadoutPill
                                .offset(x: badgeOffset.x, y: badgeOffset.y)
                                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                        }
                    }
                    .allowsHitTesting(false)
                }
                .animation(.easeOut(duration: 0.14), value: isActive)
                .onHover { isHovering = $0 }
                .onTapGesture(count: 2) {
                    callbacks.onResetScale()
                }
                .gesture(cornerResizeDragGesture)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: cornerAlignment)
    }
}

private extension HudCornerResizeHandleView {
    var cornerAlignment: Alignment {
        switch direction {
        case .topLeft:
            return .topLeading
        case .topRight:
            return .topTrailing
        case .bottomLeft:
            return .bottomLeading
        case .bottomRight:
            return .bottomTrailing
        }
    }

    var arcStrokeColor: Color {
        SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
    }

    var scaleDirectionSymbol: String {
        switch direction {
        case .topLeft, .bottomRight:
            return "arrow.up.left.and.arrow.down.right"
        case .topRight, .bottomLeft:
            return "arrow.up.right.and.arrow.down.left"
        }
    }

    var badgeOffset: CGPoint {
        switch direction {
        case .topLeft:
            return CGPoint(x: 24, y: 14)
        case .topRight:
            return CGPoint(x: -24, y: 16)
        case .bottomLeft:
            return CGPoint(x: 24, y: -14)
        case .bottomRight:
            return CGPoint(x: -24, y: -14)
        }
    }

    var scaleReadoutPill: some View {
        let textColor = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let fillColor = isDarkBackdrop
            ? SemanticTokens.bgPopoverSpec.dark.color.opacity(0.92)
            : Color.white.opacity(0.92)
        let borderColor = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.18)
            : Color.black.opacity(0.10)

        return HStack(spacing: 3) {
            Image(systemName: scaleDirectionSymbol)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(arcStrokeColor)
            Text(DropletDisplayPreferences.formatScalePercent(currentScale))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(textColor)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(Capsule(style: .continuous).fill(fillColor))
        .overlay(Capsule(style: .continuous).strokeBorder(borderColor, lineWidth: 0.5))
        .shadow(color: Color.black.opacity(isDarkBackdrop ? 0.28 : 0.08), radius: 3, y: 1)
        .fixedSize()
        .allowsHitTesting(false)
    }

    var cornerResizeDragGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { _ in
                let mouseScreen = NSEvent.mouseLocation
                if dragStartMouseScreenPoint == nil {
                    dragStartMouseScreenPoint = mouseScreen
                    dragStartScale = currentScale
                    isResizing = true
                    callbacks.onBeginResize()
                }
                guard let startPoint = dragStartMouseScreenPoint,
                      let baseScale = dragStartScale else {
                    return
                }
                let delta = CGPoint(
                    x: mouseScreen.x - startPoint.x,
                    y: mouseScreen.y - startPoint.y
                )
                callbacks.onUpdateResize(baseScale, delta)
            }
            .onEnded { _ in
                dragStartMouseScreenPoint = nil
                dragStartScale = nil
                isResizing = false
                callbacks.onEndResize()
            }
    }
}

/// 贴合展开大面板外角的 90° 微弧抓手轮廓
private struct CornerArcShape: Shape {
    let direction: HUDExpandDirection

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius: CGFloat = 13
        let inset: CGFloat = 4
        switch direction {
        case .topLeft:
            let center = CGPoint(x: rect.minX + inset + radius, y: rect.minY + inset + radius)
            path.addArc(center: center, radius: radius, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        case .topRight:
            let center = CGPoint(x: rect.maxX - inset - radius, y: rect.minY + inset + radius)
            path.addArc(center: center, radius: radius, startAngle: .degrees(270), endAngle: .degrees(360), clockwise: false)
        case .bottomLeft:
            let center = CGPoint(x: rect.minX + inset + radius, y: rect.maxY - inset - radius)
            path.addArc(center: center, radius: radius, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        case .bottomRight:
            let center = CGPoint(x: rect.maxX - inset - radius, y: rect.maxY - inset - radius)
            path.addArc(center: center, radius: radius, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        }
        return path
    }
}
