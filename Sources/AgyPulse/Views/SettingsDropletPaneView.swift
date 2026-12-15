import AgyPulseCore
import SwiftUI

/// 「水滴悬浮球」设置分栏：顶部双底预览舞台 + 可视化外环样式选择 + 渐进式粗细调节
struct SettingsDropletPaneView: View {
    let viewModel: OverlayViewModel
    @State private var permissionManager = AccessibilityPermissionManager.shared
    @State private var previewSwitchToken = 0

    var body: some View {
        let isPureLine = viewModel.dropletPreferences.ringGlowStyle == .none

        Form {
            Section {
                SettingsDropletPreviewView(
                    preferences: viewModel.dropletPreferences,
                    previewSwitchToken: previewSwitchToken
                )
            }

            dropletDisplaySection

            Section {
                SettingsRingGlowPickerGrid(
                    selectedStyle: viewModel.dropletPreferences.ringGlowStyle,
                    hairlineWidth: viewModel.dropletPreferences.outerHairlineWidth
                ) { style in
                    viewModel.setRingGlowStyle(style)
                }

                if isPureLine {
                    Picker(L10n.tr("线条粗细", en: "Line Thickness"), selection: ringWidthBinding) {
                        ForEach(DropletDisplayPreferences.ringWidthPresets, id: \.self) { preset in
                            Text(DropletDisplayPreferences.formatRingWidth(preset)).tag(preset)
                        }
                    }
                    .pickerStyle(.menu)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } header: {
                Text(L10n.tr("外环样式", en: "Ring Style"))
            } footer: {
                Text(
                    L10n.tr(
                        "外环颜色自动反映上下文用量：绿 <70%、黄 70–84%、红 ≥85%。",
                        en: "Ring color reflects context usage: green <70%, yellow 70–84%, red ≥85%."
                    )
                )
            }
            .animation(.easeInOut(duration: 0.18), value: isPureLine)

            switchAnimationSection
            SettingsRecapSectionView(viewModel: viewModel)
            SettingsAuditAlertSectionView(viewModel: viewModel)
            SettingsDiskWriteAlertSectionView(viewModel: viewModel)
            displayAndContrastSection
        }
        .formStyle(.grouped)
        .onAppear {
            _ = permissionManager.refreshScreenCaptureStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            _ = permissionManager.refreshScreenCaptureStatus()
        }
    }
}

private extension SettingsDropletPaneView {
    var dropletDisplaySection: some View {
        Section(L10n.tr("显示控制", en: "Display Controls")) {
            Toggle(isOn: showDropletBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("显示水滴悬浮球", en: "Show Floating Droplet"))
                    Text(
                        L10n.tr(
                            "关闭后平时仅保留输入框状态条；单击状态条时悬浮球会随详情面板临时出现，离开后自动消失",
                            en: "Keeps only the composer status bar; clicking it temporarily reveals the droplet & panel"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    var switchAnimationSection: some View {
        Section {
            Picker(L10n.tr("切换会话动效", en: "Session Switch Animation"), selection: switchAnimationStyleBinding) {
                ForEach(SessionSwitchAnimationStyle.allCases, id: \.self) { style in
                    Text(style.displayTitle).tag(style)
                }
            }
            .pickerStyle(.menu)
        } header: {
            Text(L10n.tr("切会话反馈", en: "Session Switch Feedback"))
        } footer: {
            Text(
                L10n.tr(
                    "在 Antigravity 切换或新建对话时，水滴球立即播放微动效（可在上方双底舞台实时预览）。",
                    en: "Plays a micro-animation on the droplet when switching or starting a chat (live preview above)."
                )
            )
        }
    }

    var displayAndContrastSection: some View {
        Section(L10n.tr("显示与反色", en: "Display & Contrast")) {
            Picker(L10n.tr("上下文进度上限", en: "Context Ring Cap"), selection: contextCapBinding) {
                ForEach(ContextRingCapMode.allCases, id: \.self) { cap in
                    Text(cap.displayTitle).tag(cap)
                }
            }
            .pickerStyle(.menu)

            Picker(L10n.tr("背景明暗适配", en: "Backdrop Contrast"), selection: contrastModeBinding) {
                ForEach(DropletContrastMode.allCases, id: \.self) { mode in
                    Text(mode.displayTitle).tag(mode)
                }
            }
            .pickerStyle(.menu)

            Toggle(isOn: showSpeedUnitBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("显示速率单位", en: "Show Speed Unit"))
                    Text(L10n.tr("在球心数字下方显示 t/s", en: "Show t/s below the center number"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: showTaskHintPillBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("显示任务微条", en: "Show Task Hint Pill"))
                    Text(L10n.tr("工作时在水滴上方浮现极简步骤提示", en: "Show a compact step pill above the droplet while working"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !permissionManager.isScreenCaptureTrusted {
                LabeledContent {
                    Button(L10n.tr("前往授权…", en: "Grant…")) {
                        AppCoordinator.shared.openPermissionGuide(for: .screenCapture)
                    }
                    .controlSize(.small)
                } label: {
                    Text(L10n.tr("水滴背景自动反色", en: "Auto Adaptive Droplet Contrast"))
                    Text(
                        L10n.tr(
                            "需「屏幕录制」权限，按悬浮球下方画面明暗自动切换对比度",
                            en: "Requires Screen Recording permission to adapt contrast to the background beneath"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    var showDropletBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.showDroplet },
            set: { viewModel.setShowDroplet($0) }
        )
    }

    var ringWidthBinding: Binding<Double> {
        Binding(
            get: { matchedPresetRingWidth(viewModel.dropletPreferences.outerHairlineWidth) },
            set: { viewModel.setOuterHairlineWidth($0) }
        )
    }

    var contextCapBinding: Binding<ContextRingCapMode> {
        Binding(
            get: { viewModel.dropletPreferences.contextCapMode },
            set: { viewModel.setContextCapMode($0) }
        )
    }

    var contrastModeBinding: Binding<DropletContrastMode> {
        Binding(
            get: { viewModel.dropletPreferences.contrastMode },
            set: { viewModel.setContrastMode($0) }
        )
    }

    var showSpeedUnitBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.showSpeedUnit },
            set: { viewModel.setShowSpeedUnit($0) }
        )
    }

    var showTaskHintPillBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.showTaskHintPill },
            set: { viewModel.setShowTaskHintPill($0) }
        )
    }

    var switchAnimationStyleBinding: Binding<SessionSwitchAnimationStyle> {
        Binding(
            get: { viewModel.dropletPreferences.sessionSwitchAnimationStyle },
            set: { style in
                viewModel.setSessionSwitchAnimationStyle(style)
                previewSwitchToken += 1
            }
        )
    }

    func matchedPresetRingWidth(_ rawWidth: Double) -> Double {
        let presets = DropletDisplayPreferences.ringWidthPresets
        return presets.min(by: { abs($0 - rawWidth) < abs($1 - rawWidth) })
            ?? DropletDisplayPreferences.defaultRingWidth
    }
}
