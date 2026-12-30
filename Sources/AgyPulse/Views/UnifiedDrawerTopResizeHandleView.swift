import AgyPulseCore
import AppKit
import SwiftUI

/// 统一状态条展开抽屉顶边垂直拉高拖拽把手（悬停切换 resizeUpDown 光标与高度微胶囊，双击恢复默认 560 pt）
struct UnifiedDrawerTopResizeHandleView: View {
    let surface: UnifiedBarSurface
    @State private var isHovering = false
    @State private var isResizing = false
    @State private var dragStartY: CGFloat?
    @State private var dragStartHeight: Double?

    var body: some View {
        let isActive = isHovering || isResizing
        let accent = SemanticTokens.accentSpec.color(isDark: surface.dark)
        let resting = surface.dark ? Color.white.opacity(0.22) : Color.black.opacity(0.16)
        let displayedHeight = surface.currentDisplayedDrawerHeight

        ZStack(alignment: .center) {
            Capsule(style: .continuous)
                .fill(isActive ? accent.opacity(0.94) : resting)
                .frame(width: isActive ? 48 : 34, height: isActive ? 4 : 3)
            if isActive {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.up.and.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(accent)
                    Text(DropletDisplayPreferences.formatUnifiedDrawerHeight(displayedHeight))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(SemanticTokens.textPrimarySpec.color(isDark: surface.dark))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule(style: .continuous).fill(
                        surface.dark
                            ? SemanticTokens.bgPopoverSpec.dark.color.opacity(0.92)
                            : Color.white.opacity(0.92)
                    )
                )
                .offset(y: 19)
                .fixedSize()
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 12)
        .contentShape(Rectangle())
        .padding(.horizontal, 48)
        .animation(.easeOut(duration: 0.14), value: isActive)
        .onHover { hovering in
            isHovering = hovering
            if hovering { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
        }
        .onDisappear {
            if isHovering { isHovering = false; NSCursor.pop() }
        }
        .onTapGesture(count: 2) { surface.resetDrawerHeight() }
        .highPriorityGesture(
            DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    let mouseY = NSEvent.mouseLocation.y
                    if dragStartY == nil {
                        dragStartY = mouseY
                        dragStartHeight = surface.currentDisplayedDrawerHeight
                        isResizing = true
                        surface.beginDrawerHeightResize()
                    }
                    guard let startY = dragStartY, let baseHeight = dragStartHeight else { return }
                    surface.updateDrawerHeightResize(startHeight: baseHeight, deltaY: mouseY - startY)
                }
                .onEnded { _ in
                    dragStartY = nil
                    dragStartHeight = nil
                    isResizing = false
                    surface.endDrawerHeightResize()
                }
        )
    }
}
