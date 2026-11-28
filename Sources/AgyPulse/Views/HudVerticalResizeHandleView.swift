import AgyPulseCore
import AppKit
import SwiftUI

/// 展开大浮窗自由边长度拖拽交互回调集（控制构造参数数量满足 Lint 规范）
struct HudVerticalResizeCallbacks {
    let onBeginResize: () -> Void
    let onUpdateResize: (Double, CGFloat) -> Void
    let onEndResize: () -> Void
    let onResetHeight: () -> Void
}

/// 展开大浮窗远离水滴自由水平边缘的长度拖拽手柄（静息极淡微条提示，悬停由后台跟踪高亮为晴海蓝并显示高度微胶囊，双击恢复 492 pt）
struct HudVerticalResizeHandleView: View {
    let direction: HUDExpandDirection
    let isDarkBackdrop: Bool
    let currentHeight: Double
    var isExternallyHovered: Bool = false
    let callbacks: HudVerticalResizeCallbacks

    @State private var isHovering = false
    @State private var isResizing = false
    @State private var dragStartMouseY: CGFloat?
    @State private var dragStartHeight: Double?

    var body: some View {
        let isActive = isExternallyHovered || isHovering || isResizing
        let handleAlignment: Alignment = growsUpward ? .top : .bottom
        let restingColor = isDarkBackdrop ? Color.white.opacity(0.20) : Color.black.opacity(0.15)
        let pillFill = isActive
            ? handleTintColor.opacity(isResizing ? 0.94 : 0.90)
            : restingColor

        ZStack(alignment: handleAlignment) {
            Color.clear
            ZStack(alignment: .center) {
                Capsule(style: .continuous)
                    .fill(pillFill)
                    .frame(width: isActive ? 48 : 30, height: isActive ? 4 : 3)

                if isActive {
                    heightReadoutPill
                        .offset(y: growsUpward ? 22 : -22)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 14)
            .contentShape(Rectangle())
            .padding(.horizontal, 28)
            .animation(.easeOut(duration: 0.14), value: isActive)
            .onHover { isHovering = $0 }
            .onTapGesture(count: 2) {
                callbacks.onResetHeight()
            }
            .gesture(verticalResizeDragGesture)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: handleAlignment)
    }
}

private extension HudVerticalResizeHandleView {
    var growsUpward: Bool {
        direction == .topLeft || direction == .topRight
    }

    var handleTintColor: Color {
        SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
    }

    var heightReadoutPill: some View {
        let textColor = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let fillColor = isDarkBackdrop
            ? SemanticTokens.bgPopoverSpec.dark.color.opacity(0.92)
            : Color.white.opacity(0.92)
        let borderColor = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.18)
            : Color.black.opacity(0.10)

        return HStack(spacing: 3) {
            Image(systemName: "arrow.up.and.down")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(handleTintColor)
            Text(DropletDisplayPreferences.formatHudHeight(currentHeight))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(textColor)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule(style: .continuous).fill(fillColor))
        .overlay(Capsule(style: .continuous).strokeBorder(borderColor, lineWidth: 0.5))
        .shadow(color: Color.black.opacity(isDarkBackdrop ? 0.28 : 0.08), radius: 3, y: 1)
        .fixedSize()
        .allowsHitTesting(false)
    }

    var verticalResizeDragGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { _ in
                let mouseY = NSEvent.mouseLocation.y
                if dragStartMouseY == nil {
                    dragStartMouseY = mouseY
                    dragStartHeight = currentHeight
                    isResizing = true
                    callbacks.onBeginResize()
                }
                guard let startY = dragStartMouseY,
                      let baseHeight = dragStartHeight else {
                    return
                }
                callbacks.onUpdateResize(baseHeight, mouseY - startY)
            }
            .onEnded { _ in
                dragStartMouseY = nil
                dragStartHeight = nil
                isResizing = false
                callbacks.onEndResize()
            }
    }
}
