import AgyPulseCore
import SwiftUI

/// 设置页「水滴悬浮球」内的 SSD 异常写入守护配置分栏（macOS 原生分组表单）
struct SettingsDiskWriteAlertSectionView: View {
    let viewModel: OverlayViewModel

    var body: some View {
        let prefs = viewModel.dropletPreferences

        Section {
            SettingsDiskWriteAlertPreviewStageView(preferences: prefs)

            Toggle(L10n.tr("SSD 异常写入提醒", en: "SSD High-Write Alert"), isOn: enabledBinding)

            if prefs.diskWriteAlertEnabled {
                Picker(L10n.tr("持续写入红线", en: "Write Rate Threshold"), selection: thresholdBinding) {
                    ForEach(DropletDisplayPreferences.diskWriteWarningRatePresetsMBps, id: \.self) { rate in
                        let label = rate == DropletDisplayPreferences.defaultDiskWriteWarningRateMBps
                            ? L10n.tr("\(rate) MB/s（推荐）", en: "\(rate) MB/s (Best)")
                            : "\(rate) MB/s"
                        Text(label).tag(rate)
                    }
                }
                .pickerStyle(.segmented)
            }

            LabeledContent(L10n.tr("在宿主窗口预览", en: "Preview on Host")) {
                HStack(spacing: 6) {
                    Button(L10n.tr("琥珀预警", en: "Amber Alert")) {
                        viewModel.presentDiskWriteAlertPreview(level: .warning)
                    }
                    .controlSize(.small)

                    Button(L10n.tr("珊瑚高危", en: "Critical Alert")) {
                        viewModel.presentDiskWriteAlertPreview(level: .critical)
                    }
                    .controlSize(.small)

                    if viewModel.diskWritePreviewSummary != nil {
                        Button(L10n.tr("清除", en: "Clear")) {
                            viewModel.clearDiskWriteAlertPreview()
                        }
                        .controlSize(.small)
                    }
                }
            }
        } header: {
            Text(L10n.tr("SSD 异常写入守护", en: "SSD Write Guard"))
        } footer: {
            Text(
                L10n.tr(
                    viewModel.isUnified ? "实时监测 Antigravity 进程组磁盘物理写入，仅持续超标时在状态条上方提醒。"
                        : "实时监测 Antigravity 进程组磁盘物理写入增量（风险版本降至 5 MB/s 提前预警），仅持续超标时弹出小球警示卡。",
                    en: "Monitors Antigravity disk write deltas (5 MB/s early guard on at-risk builds) and pops up on sustained spikes."
                )
            )
        }
    }
}

private extension SettingsDiskWriteAlertSectionView {
    var enabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.diskWriteAlertEnabled },
            set: { viewModel.setDiskWriteAlertEnabled($0) }
        )
    }

    var thresholdBinding: Binding<Int> {
        Binding(
            get: { viewModel.dropletPreferences.diskWriteWarningRateMBps },
            set: { viewModel.setDiskWriteWarningRateMBps($0) }
        )
    }
}
