import AgyPulseCore
import AppKit
import SwiftUI

/// macOS 控制中心风格菜单栏快捷控台（宿主 `.menuBarExtraStyle(.window)` 自动承载原生玻璃材质）
struct MenuBarControlCenterView: View {
    let viewModel: OverlayViewModel
    var updateManager: AppUpdateManager = .shared
    var onDismiss: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var permissionManager = AccessibilityPermissionManager.shared

    var body: some View {
        let consoleSummary = MenuBarConsoleSummary.evaluate(
            snapshot: viewModel.snapshot,
            isManuallyHidden: viewModel.isManuallyHidden,
            hasHostWindow: viewModel.trackedWindow.hostFrameCocoa != nil
        )

        VStack(alignment: .leading, spacing: 8) {
            headerSection(summary: consoleSummary)
            telemetryCard(summary: consoleSummary)
            if updateManager.status.hasPendingUpdate {
                updateAvailableBanner
            }
            quickTogglesSection
            if !permissionManager.isAccessibilityTrusted {
                accessibilityWarningBanner
            }
            Divider()
                .padding(.horizontal, 2)
            footerActionsSection
        }
        .fontWeight(.regular)
        .padding(12)
        .frame(width: 292)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            colorScheme == .dark
                ? SemanticTokens.bgPopoverSpec.dark.color.opacity(0.66)
                : Color.white.opacity(0.56)
        )
        .onAppear {
            _ = permissionManager.refreshTrustStatus()
            viewModel.setControlCenterPopoverVisible(true)
        }
        .onDisappear {
            viewModel.setControlCenterPopoverVisible(false)
        }
    }
}

private extension MenuBarControlCenterView {
    func headerSection(summary: MenuBarConsoleSummary) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AgyPulse")
                    .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusDotColor(for: summary.statusTone))
                        .frame(width: 6, height: 6)
                    Text(summary.statusSubtitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: showOverlayBinding)
                .toggleStyle(ControlCenterSwitchToggleStyle())
                .labelsHidden()
                .accessibilityLabel("显示伴随浮窗")
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }

    func telemetryCard(summary: MenuBarConsoleSummary) -> some View {
        let isDark = colorScheme == .dark
        let cardFill = isDark
            ? SemanticTokens.bgCardSpec.dark.color.opacity(0.62)
            : Color.primary.opacity(0.045)
        let cardStroke = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.primary.opacity(0.08)

        return VStack(alignment: .leading, spacing: 2) {
            Text(summary.sessionTitle)
                .font(.system(size: 13, weight: .regular))
                .lineLimit(1)
            Text(summary.metricsLine)
                .font(.system(size: 11, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 1)
        )
    }

    var quickTogglesSection: some View {
        let isExpanded = viewModel.stateMachine.isExpanded
        let isPinned = viewModel.stateMachine.isPinned
        let isAlwaysShow = viewModel.trackedWindow.isOverrideAlwaysShow

        return VStack(spacing: 2) {
            ControlCenterToggleRow(
                title: isExpanded ? "收起详情大面板" : "展开详情大面板",
                stateText: isExpanded ? "已展开" : "水滴态",
                symbolName: isExpanded
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right",
                isActive: isExpanded
            ) {
                viewModel.setManuallyHidden(false)
                if isExpanded {
                    viewModel.collapsePanel()
                } else {
                    viewModel.expandDetails()
                }
            }

            ControlCenterToggleRow(
                title: "常驻盯屏模式",
                stateText: isPinned ? "开启" : "关闭",
                symbolName: isPinned ? "pin.fill" : "pin",
                isActive: isPinned
            ) {
                viewModel.setManuallyHidden(false)
                viewModel.togglePinned()
            }

            ControlCenterToggleRow(
                title: "全局悬浮常显",
                stateText: isAlwaysShow ? "开启" : "跟随宿主",
                symbolName: "globe",
                isActive: isAlwaysShow
            ) {
                viewModel.setOverrideAlwaysShow(!isAlwaysShow)
            }

            let showStatusBar = viewModel.dropletPreferences.showComposerStatusBar
            let statusBarStateText = (showStatusBar && !permissionManager.isAccessibilityTrusted)
                ? "需授权"
                : (showStatusBar ? "已开启" : "关闭")
            ControlCenterToggleRow(
                title: "输入框状态条",
                stateText: statusBarStateText,
                symbolName: "rectangle.bottomthird.inset.filled",
                isActive: showStatusBar
            ) {
                viewModel.toggleShowComposerStatusBar()
            }
        }
    }

    var updateAvailableBanner: some View {
        ControlCenterAlertBanner(
            symbolName: "arrow.down.circle.fill",
            title: updateManager.status.bannerTitle ?? "发现新版本",
            actionTitle: updateManager.status.bannerActionTitle,
            tintColor: SemanticTokens.accent,
            fillColor: SemanticTokens.accentTint
        ) {
            dismissPopover()
            AppCoordinator.shared.checkForUpdates()
        }
    }

    var accessibilityWarningBanner: some View {
        ControlCenterAlertBanner(
            symbolName: "exclamationmark.triangle.fill",
            title: "未授辅助功能，状态条暂不显示",
            actionTitle: "前往授权",
            tintColor: SemanticTokens.warning,
            fillColor: SemanticTokens.warningTint
        ) {
            dismissPopover()
            AppCoordinator.shared.openAccessibilityGuide()
        }
    }

    var footerActionsSection: some View {
        let updateTitle: String = {
            if let pending = updateManager.status.availableUpdate {
                return "更新至 \(pending.displayVersion)…"
            }
            return "检查更新…"
        }()
        let updateTrailingHint: String? = {
            if updateManager.status.hasPendingUpdate {
                return "新版本"
            }
            if !updateManager.isUpdateSupported {
                return "开发态"
            }
            return nil
        }()

        return VStack(spacing: 2) {
            ControlCenterFooterRow(title: "重置浮窗位置", shortcutText: nil) {
                viewModel.resetAnchorToDefault()
                dismissPopover()
            }

            ControlCenterFooterRow(title: updateTitle, shortcutText: updateTrailingHint) {
                dismissPopover()
                if updateManager.isUpdateSupported {
                    AppCoordinator.shared.checkForUpdates()
                } else {
                    AppCoordinator.shared.openSettings(section: .general)
                }
            }

            ControlCenterFooterRow(title: "设置…", shortcutText: "⌘,") {
                dismissPopover()
                AppCoordinator.shared.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)

            Divider()
                .padding(.horizontal, 2)
                .padding(.vertical, 3)

            ControlCenterFooterRow(title: "退出 AgyPulse", shortcutText: "⌘Q") {
                AppCoordinator.shared.stop()
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    func dismissPopover() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

    var showOverlayBinding: Binding<Bool> {
        Binding(
            get: { !viewModel.isManuallyHidden },
            set: { visible in
                viewModel.setManuallyHidden(!visible)
            }
        )
    }

    func statusDotColor(for tone: MenuBarStatusTone) -> Color {
        switch tone {
        case .active:
            return SemanticTokens.success
        case .idle:
            return SemanticTokens.accent
        case .inactive:
            return .secondary.opacity(0.6)
        }
    }
}
