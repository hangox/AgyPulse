import AgyPulseCore
import SwiftUI

/// 设置页「水滴悬浮球」内的后台安检消耗预警配置分栏（macOS 原生分组表单）
struct SettingsAuditAlertSectionView: View {
    let viewModel: OverlayViewModel

    var body: some View {
        let prefs = viewModel.dropletPreferences

        Section {
            SettingsAuditAlertPreviewStageView(preferences: prefs)

            Toggle(
                viewModel.isUnified ? L10n.tr("状态条上方高耗提醒", en: "High-Usage Alert")
                    : L10n.tr("小球上方高耗提醒", en: "Droplet High-Usage Alert"), isOn: enabledBinding
            )

            if prefs.backgroundAuditAlertEnabled {
                Picker(L10n.tr("占比红线", en: "Share Threshold"), selection: shareThresholdBinding) {
                    ForEach(DropletDisplayPreferences.auditShareThresholdPresets, id: \.self) { percent in
                        Text(percent == 20 ? L10n.tr("20%（推荐）", en: "20% (Best)") : "\(percent)%")
                            .tag(percent)
                    }
                }
                .pickerStyle(.segmented)

                Picker(L10n.tr("绝对量红线", en: "Token Threshold"), selection: tokenThresholdBinding) {
                    ForEach(DropletDisplayPreferences.auditTokenThresholdKPresets, id: \.self) { tokensK in
                        Text(tokensK == 300 ? L10n.tr("300K（推荐）", en: "300K (Best)") : "\(tokensK)K")
                            .tag(tokensK)
                    }
                }
                .pickerStyle(.segmented)
            }

            LabeledContent(L10n.tr("在宿主窗口预览", en: "Preview on Host")) {
                HStack(spacing: 6) {
                    Button(L10n.tr("琥珀预警", en: "Amber Alert")) {
                        viewModel.presentAuditAlertPreview(level: .warning)
                    }
                    .controlSize(.small)

                    Button(L10n.tr("珊瑚高危", en: "Critical Alert")) {
                        viewModel.presentAuditAlertPreview(level: .critical)
                    }
                    .controlSize(.small)

                    if viewModel.auditPreviewSummary != nil {
                        Button(L10n.tr("清除", en: "Clear")) {
                            viewModel.clearAuditAlertPreview()
                        }
                        .controlSize(.small)
                    }
                }
            }
        } header: {
            Text(L10n.tr("后台安检消耗提醒", en: "Background Audit Usage Alert"))
        } footer: {
            Text(
                L10n.tr(
                    viewModel.isUnified ? "当本会话复审 ≥ 2 次且同时达到占比与绝对量红线时，在状态条上方提醒。"
                        : "发生时在大面板详情折叠记录；仅当本会话复审 ≥ 2 次且同时达到占比与绝对量红线时弹出小球提醒。",
                    en: "Recorded collapsed in panel when triggered; alerts pop up only when ≥ 2 audits hit both thresholds."
                )
            )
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
