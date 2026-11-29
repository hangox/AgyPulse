import AgyPulseCore
import SwiftUI

/// 设置页「水滴悬浮球」内的后台安检消耗预警配置分栏（macOS 原生分组表单）
struct SettingsAuditAlertSectionView: View {
    let viewModel: OverlayViewModel

    var body: some View {
        let prefs = viewModel.dropletPreferences

        Section {
            SettingsAuditAlertPreviewStageView(preferences: prefs)

            Toggle("小球上方高耗提醒", isOn: enabledBinding)

            if prefs.backgroundAuditAlertEnabled {
                Picker("占比红线", selection: shareThresholdBinding) {
                    ForEach(DropletDisplayPreferences.auditShareThresholdPresets, id: \.self) { percent in
                        Text(percent == 20 ? "20%（推荐）" : "\(percent)%").tag(percent)
                    }
                }
                .pickerStyle(.segmented)

                Picker("绝对量红线", selection: tokenThresholdBinding) {
                    ForEach(DropletDisplayPreferences.auditTokenThresholdKPresets, id: \.self) { tokensK in
                        Text(tokensK == 300 ? "300K（推荐）" : "\(tokensK)K").tag(tokensK)
                    }
                }
                .pickerStyle(.segmented)
            }

            LabeledContent("在宿主窗口预览") {
                HStack(spacing: 6) {
                    Button("琥珀预警") {
                        viewModel.presentAuditAlertPreview(level: .warning)
                    }
                    .controlSize(.small)

                    Button("珊瑚高危") {
                        viewModel.presentAuditAlertPreview(level: .critical)
                    }
                    .controlSize(.small)

                    if viewModel.auditPreviewSummary != nil {
                        Button("清除") {
                            viewModel.clearAuditAlertPreview()
                        }
                        .controlSize(.small)
                    }
                }
            }
        } header: {
            Text("后台安检消耗提醒")
        } footer: {
            Text("需先满足底线（本会话复审 ≥ 2 次且 ≥ 150K tokens）后弹出，避免冷启动偶发误报。")
        }
    }
}

private extension SettingsAuditAlertSectionView {
    var enabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.backgroundAuditAlertEnabled },
            set: { viewModel.setBackgroundAuditAlertEnabled($0) }
        )
    }

    var shareThresholdBinding: Binding<Int> {
        Binding(
            get: { viewModel.dropletPreferences.backgroundAuditShareThresholdPercent },
            set: { viewModel.setBackgroundAuditShareThresholdPercent($0) }
        )
    }

    var tokenThresholdBinding: Binding<Int> {
        Binding(
            get: { viewModel.dropletPreferences.backgroundAuditTokenThresholdK },
            set: { viewModel.setBackgroundAuditTokenThresholdK($0) }
        )
    }
}
