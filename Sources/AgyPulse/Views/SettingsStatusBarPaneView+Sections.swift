import AgyPulseCore
import SwiftUI

/// 「状态条」设置分栏分区实现：显示控制、屋顶萌宠伴侣与画风、自定义配置与 AI 定制
extension SettingsStatusBarPaneView {
    var displaySection: some View {
        let motionStyle = viewModel.dropletPreferences.statusBarMotionStyle
        return Section {
            if !permissionManager.isAccessibilityTrusted {
                accessibilityWarningRow
            }

            Toggle(isOn: showComposerStatusBarBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("显示输入框顶部状态条", en: "Show Composer Status Bar"))
                    Text(
                        L10n.tr(
                            "贴靠 Antigravity 输入框正上方 \(Int(ComposerStatusBarLayoutCalculator.verticalGap))pt，"
                                + "随输入高度实时跟随并自动避让局部菜单与内部弹窗",
                            en: "Docks \(Int(ComposerStatusBarLayoutCalculator.verticalGap))pt above the Antigravity "
                                + "composer, tracking height and avoiding popups"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: showQuotaDecimalsBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("配额显示小数", en: "Show Quota Decimals"))
                    Text(
                        L10n.tr(
                            "在状态条与展开面板保留 1 位小数（如 64.1%），关闭后显示整数",
                            en: "Shows 1 decimal place (e.g. 64.1%) in status bar and panel; integers when off"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: statusBarMotionEnabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("状态条流光动画", en: "Status Bar Glow Motion"))
                    Text(
                        L10n.tr(
                            "底缘或玻璃内环绕流光特效，关闭后保持静态语义色调并记住当前档位",
                            en: "Edge and glass glow motion effects; static semantic tone when off"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if motionStyle.isEnabled {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("状态动画样式", en: "Status Motion Style"))
                    SettingsStatusBarMotionCardGrid(
                        selectedStyle: motionStyle,
                        isDarkHost: previewDarkHost
                    ) { next in
                        viewModel.setStatusBarMotionStyle(next)
                    }
                    Text(motionStyle.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(L10n.tr("显示控制", en: "Display Controls"))
        }
        .animation(.easeInOut(duration: 0.18), value: motionStyle.isEnabled)
    }

    var petSection: some View {
        let petCompanion = viewModel.dropletPreferences.statusBarPetCompanion
        let petStyle = viewModel.dropletPreferences.statusBarPetRenderStyle
        let dailyStats = viewModel.petDailyStats
        return Section {
            Toggle(isOn: statusBarPetEnabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("显示屋顶萌宠", en: "Show Rooftop Pet"))
                    Text(
                        L10n.tr(
                            "独立控制屋顶宠物显隐，会自动记住上次选中的品种"
                                + "（支持单击摸头、悬停撸毛、双击喂食、拖拽与右键）",
                            en: "Toggle pet visibility & remember last pick (click, stroke, double-click treat, drag)"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if petCompanion.isEnabled {
                HStack(spacing: 6) {
                    Image(systemName: "heart.fill")
                        .font(.caption2)
                        .foregroundStyle(.pink)
                    Text(
                        L10n.tr(
                            "\(petCompanion.shortTitle) · 今日已互动 \(dailyStats.totalInteractions) 次"
                                + "（摸头 \(dailyStats.petCount) · 零食 \(dailyStats.treatCount)）",
                            en: "\(petCompanion.shortTitle) · \(dailyStats.totalInteractions) interactions today"
                                + " (\(dailyStats.petCount) pats · \(dailyStats.treatCount) treats)"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("屋顶萌宠伴侣（4 猫 + 4 狗）", en: "Rooftop Pet Companion"))
                    SettingsStatusBarPetPickerGrid(
                        selectedCompanion: petCompanion,
                        renderStyle: petStyle,
                        isDarkHost: previewDarkHost
                    ) { nextPet in
                        viewModel.setStatusBarPetCompanion(nextPet)
                    }
                    Text(petCompanion.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("萌宠画风（4 套全内建）", en: "Pet Render Style"))
                    SettingsStatusBarPetStyleCardGrid(
                        selectedStyle: petStyle,
                        sampleCompanion: petCompanion,
                        isDarkHost: previewDarkHost
                    ) { nextStyle in
                        viewModel.setStatusBarPetRenderStyle(nextStyle)
                    }
                    Text(petStyle.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(L10n.tr("屋顶萌宠与画风", en: "Rooftop Pet & Style"))
        } footer: {
            Text(
                L10n.tr(
                    "所选萌宠直接踩在状态条玻璃顶缘陪你写代码，待机静置会打盹、调工具拍击边缘、遇「↓ 回底球」自动抛物线跃过。",
                    en: "Your pet runs along the glass roof edge, naps when idle, taps on tool calls, and vaults over split gaps."
                )
            )
        }
        .animation(.easeInOut(duration: 0.18), value: petCompanion.isEnabled)
    }

    var customConfigSection: some View {
        let isCustomized = previewResult.isCustomized || viewModel.composerStatusBarState.isCustomized
        return Section {
            LabeledContent {
                HStack(spacing: 8) {
                    modeStatusPill
                    Button(L10n.tr("重载", en: "Reload")) {
                        viewModel.reloadComposerStatusBarConfig()
                        manualReloadToken &+= 1
                    }
                    .controlSize(.small)
                }
            } label: {
                Text(L10n.tr("当前模式", en: "Current Mode"))
                Text("~/.config/agypulse/statusline.json")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LabeledContent {
                HStack(spacing: 6) {
                    Button(L10n.tr("打开配置", en: "Open Config")) {
                        viewModel.openComposerStatusBarConfig()
                        manualReloadToken &+= 1
                    }
                    Button(L10n.tr("脚本模板", en: "Script Template")) {
                        viewModel.generateComposerStatusBarScriptTemplate()
                        manualReloadToken &+= 1
                    }
                    Button(
                        didCopyPrompt
                            ? L10n.tr("已复制", en: "Copied")
                            : L10n.tr("复制 AI 提示词", en: "Copy AI Prompt")
                    ) {
                        handleCopyAIPrompt()
                    }
                    if isCustomized {
                        Button(L10n.tr("恢复默认", en: "Reset")) {
                            viewModel.resetComposerStatusBarToBuiltInDefault()
                            manualReloadToken &+= 1
                        }
                    }
                }
                .controlSize(.small)
            } label: {
                Text(L10n.tr("配置与模板", en: "Config & Templates"))
                Text(L10n.tr("可一键复制指南提示词让 AI 定制样式", en: "Copy the guide prompt for AI to customize styles"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(L10n.tr("自定义样式与 AI 定制", en: "Custom Styles & AI Prompt"))
        } footer: {
            Text(
                L10n.tr(
                    "支持声明式 JSON（1~3 行、免脚本）和外部 command 脚本（Bun / Node / Python / Shell），修改保存后立即热重载。",
                    en: "Supports declarative JSON (1–3 lines) and external command scripts "
                        + "(Bun / Node / Python / Shell) with instant hot-reload."
                )
            )
        }
    }

    private var accessibilityWarningRow: some View {
        LabeledContent {
            Button(L10n.tr("前往授权…", en: "Grant…")) {
                AppCoordinator.shared.openPermissionGuide(for: .accessibility)
            }
            .controlSize(.small)
        } label: {
            Label {
                Text(L10n.tr("未授予「辅助功能」权限", en: "Accessibility Permission Required"))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(SemanticTokens.warning)
            }
            Text(
                L10n.tr(
                    "桌面输入框状态条当前不会显示；授权后立即自动生效，无需重启",
                    en: "Composer status bar stays hidden until granted; takes effect immediately without restart"
                )
            )
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var modeStatusPill: some View {
        let hasError = previewResult.errorHint != nil
        let isCustomized = previewResult.isCustomized
        let tint: Color = hasError ? .orange : (isCustomized ? .blue : .green)

        return HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(previewResult.modeTitle).font(.caption.weight(.medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule(style: .continuous).fill(tint.opacity(0.14)))
    }

    private var showComposerStatusBarBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.showComposerStatusBar },
            set: { viewModel.setShowComposerStatusBar($0) }
        )
    }

    private var showQuotaDecimalsBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.showQuotaDecimals },
            set: { viewModel.setShowQuotaDecimals($0) }
        )
    }

    private var statusBarMotionEnabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.statusBarMotionStyle.isEnabled },
            set: { viewModel.setStatusBarMotionEnabled($0) }
        )
    }

    private var statusBarPetEnabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.statusBarPetCompanion.isEnabled },
            set: { viewModel.setStatusBarPetEnabled($0) }
        )
    }

    private func handleCopyAIPrompt() {
        viewModel.copyComposerStatusBarAIPrompt()
        didCopyPrompt = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            didCopyPrompt = false
        }
    }
}
