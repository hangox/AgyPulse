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

            Section {
                SettingsRingGlowPickerGrid(
                    selectedStyle: viewModel.dropletPreferences.ringGlowStyle,
                    hairlineWidth: viewModel.dropletPreferences.outerHairlineWidth
                ) { style in
                    viewModel.setRingGlowStyle(style)
                }

                if isPureLine {
                    Picker("线条粗细", selection: ringWidthBinding) {
                        ForEach(DropletDisplayPreferences.ringWidthPresets, id: \.self) { preset in
                            Text(DropletDisplayPreferences.formatRingWidth(preset)).tag(preset)
                        }
                    }
                    .pickerStyle(.menu)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } header: {
                Text("外环样式")
            } footer: {
                Text("外环颜色自动反映上下文用量：绿 <70%、黄 70–84%、红 ≥85%。")
            }
            .animation(.easeInOut(duration: 0.18), value: isPureLine)

            switchAnimationSection
            SettingsRecapSectionView(viewModel: viewModel)
            SettingsAuditAlertSectionView(viewModel: viewModel)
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
    var switchAnimationSection: some View {
        Section {
            Picker("切换会话动效", selection: switchAnimationStyleBinding) {
                ForEach(SessionSwitchAnimationStyle.allCases, id: \.self) { style in
                    Text(style.displayTitle).tag(style)
                }
            }
            .pickerStyle(.menu)
        } header: {
            Text("切会话反馈")
        } footer: {
            Text("在 Antigravity 切换或新建对话时，水滴球立即播放微动效（可在上方双底舞台实时预览）。")
        }
    }

    var displayAndContrastSection: some View {
        Section("显示与反色") {
            Picker("上下文进度上限", selection: contextCapBinding) {
                ForEach(ContextRingCapMode.allCases, id: \.self) { cap in
                    Text(cap.displayTitle).tag(cap)
                }
            }
            .pickerStyle(.menu)

            Picker("背景明暗适配", selection: contrastModeBinding) {
                ForEach(DropletContrastMode.allCases, id: \.self) { mode in
                    Text(mode.displayTitle).tag(mode)
                }
            }
            .pickerStyle(.menu)

            Toggle(isOn: showSpeedUnitBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("显示速率单位")
                    Text("在球心数字下方显示 t/s")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: showTaskHintPillBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("显示任务微条")
                    Text("工作时在水滴上方浮现极简步骤提示")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !permissionManager.isScreenCaptureTrusted {
                LabeledContent {
                    Button("前往授权…") {
                        AppCoordinator.shared.openPermissionGuide(for: .screenCapture)
                    }
                    .controlSize(.small)
                } label: {
                    Text("水滴背景自动反色")
                    Text("需「屏幕录制」权限，按悬浮球下方画面明暗自动切换对比度")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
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
