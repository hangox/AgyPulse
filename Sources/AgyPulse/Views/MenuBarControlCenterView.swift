import AgyPulseCore
import AppKit
import SwiftUI

/// macOS 控制中心风格菜单栏快捷控台（宿主 `.menuBarExtraStyle(.window)` 自动承载原生玻璃材质）
struct MenuBarControlCenterView: View {
    let viewModel: OverlayViewModel
    var updateManager: AppUpdateManager = .shared
    var starPromptManager: StarPromptManager = .shared
    var onDismiss: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var permissionManager = AccessibilityPermissionManager.shared
    @State private var diagnosticCopyBadge: String?

    var body: some View {
        let consoleSummary = MenuBarConsoleSummary.evaluate(
            snapshot: viewModel.snapshot,
            isManuallyHidden: viewModel.isManuallyHidden,
            hasHostWindow: viewModel.trackedWindow.hostFrameCocoa != nil,
            isDropletEnabled: viewModel.modePolicy.effectiveShowDroplet,
            isStatusBarEnabled: viewModel.isUnified || viewModel.dropletPreferences.showComposerStatusBar
        )

        VStack(alignment: .leading, spacing: 8) {
            headerSection(summary: consoleSummary)
            telemetryCard(summary: consoleSummary)
            if viewModel.isUnified {
                unifiedToggles
            } else {
                if updateManager.status.hasPendingUpdate {
                    updateAvailableBanner
                } else if starPromptManager.shouldShowMenuBarBanner(
                    hasPendingUpdate: updateManager.status.hasPendingUpdate,
                    isAccessibilityTrusted: permissionManager.isAccessibilityTrusted
                ) {
                    starPromptBanner
                }
                quickTogglesSection
                if !permissionManager.isAccessibilityTrusted {
                    accessibilityWarningBanner
                }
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
        .id(viewModel.languageRevision)
    }
}

private extension MenuBarControlCenterView {
    func headerSection(summary: MenuBarConsoleSummary) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AgyPulseCoreInfo.localizedDisplayName)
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
                .accessibilityLabel(L10n.tr("显示伴随浮窗", en: "Show Floating Companion"))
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

    var unifiedToggles: some View {
        let pinned = viewModel.unified.pinnedID != nil
        let expanded = pinned || viewModel.expandedDrawerHostWindowID != nil
            || CodexCompanionCoordinator.shared.expandedDrawerHostWindowID != nil
        return VStack(spacing: 2) {
            ControlCenterToggleRow(
                title: expanded ? L10n.tr("收起详情面板", en: "Close Details") : L10n.tr("展开详情面板", en: "Open Details"),
                stateText: expanded ? L10n.tr("已展开", en: "Open") : L10n.tr("收起", en: "Closed"),
                symbolName: "rectangle.expand.vertical", isActive: expanded
            ) {
                dismissPopover()
                viewModel.toggleUnifiedDetails()
            }
            ControlCenterToggleRow(
                title: L10n.tr("常驻盯屏模式", en: "Pin Panel"),
                stateText: pinned ? L10n.tr("开启", en: "On") : L10n.tr("关闭", en: "Off"),
                symbolName: pinned ? "pin.fill" : "pin", isActive: pinned
            ) {
                viewModel.toggleUnifiedPin()
            }
            cornerPetToggleRow
            Label(L10n.tr("悬浮球已合并到状态条", en: "Droplet merged into status bar"), systemImage: "checkmark.circle")
                .font(.caption).foregroundStyle(SemanticTokens.accent)
                .frame(maxWidth: .infinity, alignment: .leading).padding(7)
        }
    }

    var quickTogglesSection: some View {
        let isExpanded = viewModel.stateMachine.isExpanded
        let isPinned = viewModel.stateMachine.isPinned

        return VStack(spacing: 2) {
            ControlCenterToggleRow(
                title: isExpanded
                    ? L10n.tr("收起详情大面板", en: "Collapse Detail Panel")
                    : L10n.tr("展开详情大面板", en: "Expand Detail Panel"),
                stateText: isExpanded ? L10n.tr("已展开", en: "Expanded") : L10n.tr("水滴态", en: "Droplet"),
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
                title: L10n.tr("常驻盯屏模式", en: "Always-On Pin Mode"),
                stateText: isPinned ? L10n.tr("开启", en: "On") : L10n.tr("关闭", en: "Off"),
                symbolName: isPinned ? "pin.fill" : "pin",
                isActive: isPinned
            ) {
                viewModel.setManuallyHidden(false)
                viewModel.togglePinned()
            }

            let showDroplet = viewModel.dropletPreferences.showDroplet
            ControlCenterToggleRow(
                title: L10n.tr("水滴悬浮球", en: "Floating Droplet"),
                stateText: showDroplet ? L10n.tr("已开启", en: "On") : L10n.tr("关闭", en: "Off"),
                symbolName: showDroplet ? "drop.circle.fill" : "drop.circle",
                isActive: showDroplet
            ) {
                if !showDroplet {
                    viewModel.setManuallyHidden(false)
                }
                viewModel.toggleShowDroplet()
            }

            composerStatusBarToggleRow
            cornerPetToggleRow
        }
    }

    var cornerPetToggleRow: some View {
        let petEnabled = CornerPetCoordinator.shared.preferences.isEnabled
        return ControlCenterToggleRow(
            title: L10n.tr("窗口边缘萌宠", en: "Corner Pet"),
            stateText: petEnabled ? CornerPetCoordinator.shared.selectedPetDisplayTitle : L10n.tr("关闭", en: "Off"),
            symbolName: CornerPetCoordinator.shared.selectedPetSymbolName,
            isActive: petEnabled
        ) {
            if !petEnabled { viewModel.setManuallyHidden(false) }
            CornerPetCoordinator.shared.toggleEnabled()
        }
    }

    var composerStatusBarToggleRow: some View {
        let showStatusBar = viewModel.dropletPreferences.showComposerStatusBar
        let presentation = ComposerStatusBarTogglePresentation.evaluate(
            preferenceEnabled: showStatusBar,
            isAccessibilityTrusted: permissionManager.isAccessibilityTrusted
        )
        return ControlCenterToggleRow(
            title: L10n.tr("输入框状态条", en: "Composer Status Bar"),
            stateText: presentation.controlCenterStateText,
            symbolName: presentation.contextMenuSymbolName,
            isActive: presentation.isVisuallyActive
        ) {
            switch presentation.tapAction {
            case .togglePreference:
                if !showStatusBar {
                    viewModel.setManuallyHidden(false)
                }
                viewModel.toggleShowComposerStatusBar()
            case .requestAccessibilityPermission:
                viewModel.setManuallyHidden(false)
                viewModel.setShowComposerStatusBar(true)
                dismissPopover()
                AppCoordinator.shared.openAccessibilityGuide()
            }
        }
    }

    var updateAvailableBanner: some View {
        ControlCenterAlertBanner(
            symbolName: "arrow.down.circle.fill",
            title: updateManager.status.bannerTitle ?? L10n.tr("发现新版本", en: "Update Available"),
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
            title: L10n.tr("未授辅助功能，状态条暂不显示", en: "Accessibility required for status bar"),
            actionTitle: L10n.tr("前往授权", en: "Grant"),
            tintColor: SemanticTokens.warning,
            fillColor: SemanticTokens.warningTint
        ) {
            dismissPopover()
            AppCoordinator.shared.openAccessibilityGuide()
        }
    }

    var starPromptBanner: some View {
        ControlCenterAlertBanner(
            symbolName: "star.fill",
            title: L10n.tr("用得顺手吗？点颗 Star", en: "Enjoying AgyPulse?"),
            actionTitle: L10n.tr("去支持", en: "Star"),
            tintColor: SemanticTokens.warning,
            fillColor: SemanticTokens.warningTint,
            onDismiss: {
                starPromptManager.dismissMenuBarBanner()
            },
            action: {
                dismissPopover()
                starPromptManager.openGitHubForStar()
            }
        )
    }

    var footerActionsSection: some View {
        let updateTitle: String = {
            if let pending = updateManager.status.availableUpdate {
                return L10n.tr(
                    "更新至 \(pending.displayVersion)…",
                    en: "Update to \(pending.displayVersion)…"
                )
            }
            return L10n.tr("检查更新…", en: "Check for Updates…")
        }()
        let updateTrailingHint: String? = {
            if updateManager.status.hasPendingUpdate {
                return L10n.tr("新版本", en: "New")
            }
            if !updateManager.isUpdateSupported {
                return L10n.tr("开发态", en: "Dev")
            }
            return nil
        }()

        return VStack(spacing: 2) {
            ControlCenterFooterRow(title: L10n.tr("重置浮窗位置", en: "Reset Floating Position"), shortcutText: nil) {
                viewModel.resetAnchorToDefault()
                dismissPopover()
            }

            ControlCenterFooterRow(
                title: L10n.tr("复制 AI 诊断包（提 PR）", en: "Copy AI Diagnostic (PR)"),
                shortcutText: diagnosticCopyBadge ?? "AI"
            ) {
                diagnosticCopyBadge = L10n.tr("采集中", en: "...")
                Task { @MainActor in
                    _ = await viewModel.copyAIDiagnosticPrompt()
                    diagnosticCopyBadge = L10n.tr("已复制", en: "Copied")
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    diagnosticCopyBadge = nil
                }
            }

            ControlCenterFooterRow(title: updateTitle, shortcutText: updateTrailingHint) {
                dismissPopover()
                if updateManager.isUpdateSupported {
                    AppCoordinator.shared.checkForUpdates()
                } else {
                    AppCoordinator.shared.openSettings(section: .general)
                }
            }

            ControlCenterFooterRow(title: L10n.tr("设置…", en: "Settings…"), shortcutText: "⌘,") {
                dismissPopover()
                AppCoordinator.shared.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)

            Divider()
                .padding(.horizontal, 2)
                .padding(.vertical, 3)

            ControlCenterFooterRow(title: L10n.tr("退出反反重力条", en: "Quit AgyPulse"), shortcutText: "⌘Q") {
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
