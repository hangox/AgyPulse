import AgyPulseCore
import SwiftUI

/// 「状态条」设置分栏分区实现：显示控制、屋顶萌宠伴侣与画风、自定义配置与 AI 定制
extension SettingsStatusBarPaneView {
    var displaySection: some View {
        let barPrefs = viewModel.resolvedStatusBarPreferences(for: selectedScope)
        let motionStyle = barPrefs.statusBarMotionStyle
        return Section {
            if !permissionManager.isAccessibilityTrusted {
                accessibilityWarningRow
            }

            Toggle(isOn: showComposerStatusBarBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("显示输入框顶部状态条", en: "Show Composer Status Bar"))
                    Text(statusBarTargetDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if shouldShowCodexSupportToggle {
                Toggle(isOn: enableCodexStatusBarBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.tr("同时支持 ChatGPT (Codex) 桌面版", en: "Also Support ChatGPT (Codex)"))
                        Text(
                            L10n.tr(
                                "在 ChatGPT (Codex) 桌面版窗口同步挂载状态条与窗口萌宠（若已开启），纯只读本地日志与零入侵定位",
                                en: "Also attach the Composer status bar and corner pet to desktop ChatGPT windows via read-only inspection"
                            )
                        )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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

            if shouldShowPathDropToggle {
                Toggle(isOn: swapComposerAndStatusBarDropBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.tr("接管输入框拖放（与状态条互换）", en: "Swap Composer & Status Bar Drop"))
                        Text(
                            L10n.tr(
                                "默认：拖到状态条走智能分流（小图缩略图、大文件/目录换行路径），输入框保持原生；"
                                    + "开启后互换：拖到输入框走智能分流，拖到状态条走原生；拖入时按住 ⌥ 强制填路径",
                                en: "Default: drop on status bar for smart routing (thumbnails for small images, paths otherwise), "
                                    + "composer stays native. When on: swapped. Hold ⌥ while dropping to force paths"
                            )
                        )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            statusBarScaleRow(for: barPrefs)

            if selectedScope != .globalDefault {
                hostAppearanceOverrideRows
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
                        viewModel.setStatusBarMotionStyle(next, for: selectedScope)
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

    private func statusBarScaleRow(for barPrefs: StatusBarHostPreferences) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                if abs(barPrefs.statusBarScale - DropletDisplayPreferences.defaultStatusBarScale) > 0.01 {
                    Button("100%") {
                        viewModel.resetStatusBarScale(for: selectedScope)
                    }
                    .controlSize(.mini)
                }
                Slider(
                    value: statusBarScaleBinding,
                    in: DropletDisplayPreferences.minStatusBarScale ... DropletDisplayPreferences.maxStatusBarScale,
                    onEditingChanged: { editing in
                        if !editing {
                            viewModel.persistStatusBarPreferences()
                        }
                    }
                )
                .frame(width: 120)

                Text(
                    DropletDisplayPreferences.formatStatusBarScalePercent(barPrefs.statusBarScale)
                )
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
            }
        } label: {
            Text(L10n.tr("状态条大小", en: "Status Bar Size"))
            Text(
                L10n.tr(
                    "等比放大文字、状态条高度与屋顶萌宠（85% ~ 150%），拖动滑块实时预览",
                    en: "Scales text, bar height, and rooftop pet proportionally (85%-150%) with live preview"
                )
            )
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var hostAppearanceOverrideRows: some View {
        Picker(L10n.tr("背景明暗适配", en: "Backdrop Contrast"), selection: statusBarContrastModeBinding) {
            ForEach(DropletContrastMode.allCases, id: \.self) { mode in
                Text(mode.displayTitle).tag(mode)
            }
        }
        .pickerStyle(.menu)

        Picker(L10n.tr("液态玻璃质感", en: "Liquid Glass Style"), selection: statusBarGlassIntensityBinding) {
            ForEach(LiquidGlassIntensity.allCases, id: \.self) { intensity in
                Text(intensity.shortTitle).tag(intensity)
            }
        }
        .pickerStyle(.menu)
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
