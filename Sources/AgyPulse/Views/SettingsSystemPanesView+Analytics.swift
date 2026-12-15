import AgyPulseCore
import SwiftUI

/// 「通用」设置分栏的匿名安装与版本统计隐私开关与重置扩展
extension SettingsGeneralPaneView {
    var analyticsSection: some View {
        Section {
            Toggle(
                L10n.tr(
                    "发送匿名安装、版本与崩溃摘要统计",
                    en: "Send Anonymous Install, Version & Crash Analytics"
                ),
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
                    "仅在首次安装、版本升级或发生崩溃时上报纯技术元数据与脱敏栈摘要（仅异常类型与匿名函数栈），"
                        + "不含用户路径、对话、代码、IP 或硬件标识，无日常心跳；开源自编译构建默认不上报。",
                    en: "Sends technical metadata on install/upgrade and sanitized crash stack summaries (exception type & symbols only)—"
                        + "no user paths, prompts, code, IP, hardware IDs, or daily heartbeats. Self-compiled builds do not report."
                )
            )
        }
    }

    private var analyticsEnabledBinding: Binding<Bool> {
        Binding(
            get: { analyticsReporter.isEnabled },
            set: { newValue in
                analyticsReporter.setEnabled(newValue)
                if newValue {
                    CrashReportCoordinator.shared.scanAndReportOnLaunchIfNeeded(isAnalyticsEnabled: true)
                }
            }
        )
    }
}
