import AgyPulseCore
import SwiftUI

/// 紧贴「系统设置」侧边的无焦点权限辅助伴随浮窗视图（统一支持辅助功能与录屏与系统录音）
struct AccessibilityDragGrantCardView: View {
    let permissionManager: AccessibilityPermissionManager
    var permissionKind: SystemPermissionKind = .accessibility
    var dockSide: SystemSettingsDockSide = .right
    var onDragStateChanged: ((Bool) -> Void)?
    var onDismiss: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var postDragRefreshTask: Task<Void, Never>?

    private var isPermissionGranted: Bool {
        permissionManager.isGranted(for: permissionKind)
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let strokeColor = isDark ? Color.white.opacity(0.14) : Color.primary.opacity(0.08)

        VStack(spacing: 0) {
            dockedTopBar
            Spacer(minLength: 4)
            if isPermissionGranted {
                DockedGrantedContentView(
                    subtitle: AccessibilityGrantEvaluator.grantedSubtitle(for: permissionKind),
                    onDismiss: onDismiss
                )
            } else {
                dockedUntrustedContent(isDark: isDark)
            }
            Spacer(minLength: 4)
            dockedBottomAction
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 216, height: 276)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(strokeColor, lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.22), value: isPermissionGranted)
        .onDisappear {
            postDragRefreshTask?.cancel()
            postDragRefreshTask = nil
        }
    }

    private var dockedTopBar: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(
                    isPermissionGranted
                        ? SemanticTokens.successSpec.color
                        : SemanticTokens.accentSpec.color
                )
                .frame(width: 7, height: 7)
            Text(AccessibilityGrantEvaluator.systemPrivacyPaneTitle(for: permissionKind))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
            Spacer(minLength: 4)
            CompanionCloseButton {
                onDismiss?()
            }
        }
    }

    private func dockedUntrustedContent(isDark: Bool) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if dockSide == .right {
                    FlowingDragArrowStrip(direction: .left)
                }

                DraggableAppBundleTileView(
                    dragTarget: permissionManager.dragTarget,
                    onDragStarted: {
                        onDragStateChanged?(true)
                    },
                    onDragEnded: {
                        onDragStateChanged?(false)
                        schedulePostDragRefresh()
                    }
                )

                if dockSide == .left {
                    FlowingDragArrowStrip(direction: .right)
                }
            }

            VStack(spacing: 2) {
                Text(AccessibilityGrantEvaluator.dockPrimaryHint(for: dockSide))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(AccessibilityGrantEvaluator.dockSecondaryHint(for: permissionManager.dragTarget))
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryHintColor)
                    .lineLimit(1)
            }

            if permissionManager.dragTarget.bundleURL != nil {
                Text(AccessibilityGrantEvaluator.recoveryHint(for: permissionKind))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(isDark ? 0.08 : 0.045))
                    )
            }
        }
    }

    private var secondaryHintColor: Color {
        if case .unavailableInDevMode = permissionManager.dragTarget {
            return SemanticTokens.warningSpec.color
        }
        return .secondary
    }

    @ViewBuilder
    private var dockedBottomAction: some View {
        if !isPermissionGranted {
            if dockSide == .floatingFallback {
                Button(L10n.tr("打开系统设置", en: "Open System Settings")) {
                    _ = permissionManager.openSettings(for: permissionKind)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else {
                Button(L10n.tr("在访达中显示", en: "Show in Finder")) {
                    _ = permissionManager.revealAppInFinder()
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
                .disabled(permissionManager.dragTarget.bundleURL == nil)
            }
        }
    }

    private func schedulePostDragRefresh() {
        _ = permissionManager.refreshStatus(for: permissionKind)
        postDragRefreshTask?.cancel()
        postDragRefreshTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            _ = permissionManager.refreshStatus(for: permissionKind)
        }
    }
}

/// 伴随卡右上角轻巧关闭圆钮
private struct CompanionCloseButton: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(isHovered ? .primary : .secondary)
                .frame(width: 20, height: 20)
                .background(
                    Circle()
                        .fill(Color.primary.opacity(isHovered ? 0.12 : 0.05))
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityLabel(L10n.tr("关闭引导", en: "Close Guide"))
    }
}

/// 轻柔双向流动引导箭头（随停靠在系统设置左侧或右侧自适应指向）
private struct FlowingDragArrowStrip: View {
    enum Direction {
        case left
        case right

        var symbolName: String {
            self == .left ? "chevron.left" : "chevron.right"
        }
    }

    let direction: Direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var enabled = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.36, paused: !enabled)) { context in
            let tick = Int(context.date.timeIntervalSinceReferenceDate / 0.36) % 2
            HStack(spacing: 1) {
                ForEach(0..<2, id: \.self) { index in
                    let activeStep = direction == .right ? index : (1 - index)
                    Image(systemName: direction.symbolName)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(SemanticTokens.accentSpec.color)
                        .opacity(!enabled || tick == activeStep ? 0.95 : 0.25)
                        .animation(enabled ? .easeInOut(duration: 0.24) : nil, value: tick)
                }
            }
        }
        .background { OverlayMotionReader(enabled: $enabled, requested: !reduceMotion).allowsHitTesting(false) }
        .accessibilityHidden(true)
    }
}

/// 伴随卡已授权完成态反馈
private struct DockedGrantedContentView: View {
    let subtitle: String
    var onDismiss: (() -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(SemanticTokens.successSpec.color)

            Text(L10n.tr("权限已生效", en: "Permission Granted"))
                .font(.system(size: 14, weight: .semibold))

            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button(L10n.tr("完成", en: "Done")) {
                onDismiss?()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
    }
}

#if DEBUG
#Preview("设备控制 · 贴靠右侧") {
    let previewManager = AccessibilityPermissionManager(
        trustChecker: { false },
        screenCaptureChecker: { false },
        bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"),
        bundleIdentifier: "com.apple.Safari"
    )
    AccessibilityDragGrantCardView(
        permissionManager: previewManager,
        permissionKind: .accessibility,
        dockSide: .right,
        onDismiss: {}
    )
    .padding(20)
}

#Preview("录屏与系统录音 · 贴靠左侧") {
    let previewManager = AccessibilityPermissionManager(
        trustChecker: { false },
        screenCaptureChecker: { false },
        bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"),
        bundleIdentifier: "com.apple.Safari"
    )
    AccessibilityDragGrantCardView(
        permissionManager: previewManager,
        permissionKind: .screenCapture,
        dockSide: .left,
        onDismiss: {}
    )
    .padding(20)
}

#Preview("伴随卡 · 已授权") {
    let grantedManager = AccessibilityPermissionManager(
        trustChecker: { true },
        screenCaptureChecker: { true },
        bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"),
        bundleIdentifier: "com.apple.Safari"
    )
    AccessibilityDragGrantCardView(
        permissionManager: grantedManager,
        permissionKind: .screenCapture,
        dockSide: .right,
        onDismiss: {}
    )
    .padding(20)
}
#endif
