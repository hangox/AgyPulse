import AgyPulseCore
import SwiftUI

/// 「通用」设置分栏中的多设备今日消耗 iCloud Drive 同步区块
struct SettingsDailyUsageSyncSectionView: View {
    let viewModel: OverlayViewModel

    @State private var deviceNameDraft: String = ""

    var body: some View {
        let prefs = viewModel.dailyUsageSyncPreferences
        let icloudAvailable = DailyUsageSyncPreferences.isICloudDriveAvailable()
        let deviceCount = viewModel.snapshot.dailyUsage.syncedDeviceCount

        Section {
            Toggle(
                L10n.tr("通过 iCloud Drive 同步多设备今日消耗", en: "Sync Daily Usage via iCloud Drive"),
                isOn: syncEnabledBinding
            )

            LabeledContent {
                SettingsStatusBadgeView(
                    title: statusBadgeTitle(isEnabled: prefs.isEnabled, icloudAvailable: icloudAvailable, deviceCount: deviceCount),
                    isGranted: icloudAvailable
                )
            } label: {
                Text(L10n.tr("同步状态", en: "Sync Status"))
                Text(
                    icloudAvailable
                        ? L10n.tr("iCloud Drive 已挂载 · 固定单文件分片无冲突", en: "iCloud Drive ready · Per-device single file")
                        : L10n.tr("未检测到 iCloud Drive 目录（可在系统设置中开启）", en: "iCloud Drive folder not detected")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if prefs.isEnabled {
                deviceNameRow
                actionButtonsRow
            }
        } header: {
            Text(L10n.tr("多设备统计同步", en: "Multi-Mac Daily Sync"))
        } footer: {
            Text(
                L10n.tr(
                    "每台 Mac 仅原子覆写自己独立的 1 个 JSON 分片，不建日期目录、不产生冲突副本；"
                        + "仅汇总同日分片，跨自然日自动忽略离线设备。首次开启时系统会请求一次 iCloud Drive 访问授权。",
                    en: "Each Mac writes a single device JSON shard without date folders or conflicts. "
                        + "Only shards matching today's date are merged."
                )
            )
        }
        .onAppear {
            deviceNameDraft = prefs.deviceDisplayName
        }
    }

    private var deviceNameRow: some View {
        LabeledContent(L10n.tr("本机名称", en: "Device Name")) {
            TextField(DailyUsageSyncPreferences.defaultDeviceDisplayName(), text: $deviceNameDraft)
                .textFieldStyle(.roundedBorder)
                .frame(width: 190)
                .onSubmit {
                    viewModel.setDailyUsageSyncDeviceName(deviceNameDraft)
                }
                .onChange(of: deviceNameDraft) { _, newValue in
                    if newValue != viewModel.dailyUsageSyncPreferences.deviceDisplayName {
                        viewModel.setDailyUsageSyncDeviceName(newValue)
                    }
                }
        }
    }

    private var actionButtonsRow: some View {
        LabeledContent(L10n.tr("分片目录", en: "Shard Folder")) {
            HStack(spacing: 8) {
                Button(L10n.tr("立即同步", en: "Sync Now")) {
                    viewModel.triggerManualDailyUsageSync()
                }
                .controlSize(.small)

                Button(L10n.tr("在 Finder 中打开…", en: "Open in Finder…")) {
                    viewModel.openDailyUsageSyncDirectory()
                }
                .controlSize(.small)
            }
        }
    }

    private var syncEnabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dailyUsageSyncPreferences.isEnabled },
            set: { viewModel.setDailyUsageSyncEnabled($0) }
        )
    }

    private func statusBadgeTitle(isEnabled: Bool, icloudAvailable: Bool, deviceCount: Int) -> String {
        guard icloudAvailable else {
            return L10n.tr("iCloud 未就绪", en: "iCloud Unavailable")
        }
        if !isEnabled {
            return L10n.tr("未开启", en: "Off")
        }
        if deviceCount > 1 {
            return L10n.tr("已同步 \(deviceCount) 台", en: "\(deviceCount) Macs")
        }
        return L10n.tr("已开启 · 单机", en: "On · 1 Mac")
    }
}
