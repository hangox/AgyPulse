import AgyPulseCore
import SwiftUI

/// 「通用」设置分栏的匿名安装与版本统计隐私开关与重置扩展
extension SettingsGeneralPaneView {
    var analyticsSection: some View {
        Section {
            Toggle(
                L10n.tr("发送匿名安装与版本统计", en: "Send Anonymous Install & Version Analytics"),
                isOn: analyticsEnabledBinding
            )

            LabeledContent {
                HStack(spacing: 8) {
                    if analyticsReporter.hasJustResetDistinctId {
                        Text(L10n.tr("已重置", en: "Reset"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button(L10n.tr("重置匿名统计 ID", en: "Reset Anonymous Analytics ID")) {
                        analyticsReporter.resetDistinctId()
                    }
                    .controlSize(.small)
                }
            } label: {
                Text(L10n.tr("匿名统计标识符", en: "Anonymous Analytics ID"))
                Text(
                    L10n.tr(
                        "仅本地随机生成 UUID v4，重置后将与历史版本记录断开关联",
                        en: "Randomly generated UUID v4; resetting unlinks future events from previous versions"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(L10n.tr("隐私与统计", en: "Privacy & Analytics"))
        } footer: {
            Text(
                L10n.tr(
                    "仅在首次安装或版本升级时上报一次纯技术元数据（版本、架构、系统主版本与语言），"
                        + "不含对话、代码、IP 或硬件标识，无日常心跳；开源自编译构建默认不上报。",
                    en: "Sends technical metadata (version, arch, OS major version, locale) once on install or upgrade—"
                        + "no prompts, code, IP, hardware IDs, or daily heartbeats. Self-compiled builds do not report."
                )
            )
        }
    }

    private var analyticsEnabledBinding: Binding<Bool> {
        Binding(
            get: { analyticsReporter.isEnabled },
            set: { analyticsReporter.setEnabled($0) }
        )
    }
}
