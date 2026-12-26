import AgyPulseCore
import SwiftUI

/// 「通用」设置分栏中的 Claude 周周期自动激活配置区块
struct SettingsClaudeWeeklyCycleSectionView: View {
    let viewModel: OverlayViewModel

    var body: some View {
        let prefs = viewModel.claudeWeeklyCyclePreferences
        let status = viewModel.claudeWeeklyCycleStatus
        let detectedPath = viewModel.detectedAgyCLIPath

        Section {
            Toggle(
                L10n.tr("自动激活 Claude 周周期", en: "Auto-Activate Claude Weekly Cycle"),
                isOn: enabledBinding
            )

            statusRow(status: status, prefs: prefs)

            if prefs.isEnabled {
                modelPickerRow(prefs: prefs, detectedPath: detectedPath)
                manualActionRow(status: status, detectedPath: detectedPath)
            }
        } header: {
            Text(L10n.tr("Claude 周周期自动激活", en: "Claude Weekly Cycle Auto-Activation"))
        } footer: {
            Text(
                L10n.tr(
                    "Antigravity 的 Claude 模型未使用时不会开启 7 天周周期。"
                        + "开启后在检测到未激活且周额度满额时，自动通过 agy 发送一条极简探测消息唤醒周期，并立即清理临时会话。",
                    en: "Antigravity does not start Claude's 7-day cycle until used. "
                        + "When inactive and at full weekly quota, AgyPulse sends a minimal agy probe and cleans up the temp session."
                )
            )
        }
        .onAppear {
            if viewModel.recapModelCatalog.agyModels.isEmpty, detectedPath != nil {
                viewModel.refreshRecapAgyModels(force: false, debounceMs: 0)
            }
        }
    }
}

private extension SettingsClaudeWeeklyCycleSectionView {
    func statusRow(status: ClaudeWeeklyCycleStatus, prefs: ClaudeWeeklyCyclePreferences) -> some View {
        LabeledContent {
            if case .activating = status {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.tr("唤醒中…", en: "Activating…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                let badge = statusBadgeInfo(for: status)
                SettingsStatusBadgeView(title: badge.title, isGranted: badge.isPositive)
            }
        } label: {
            Text(L10n.tr("当前状态", en: "Status"))
            Text(statusSubtitle(for: status, prefs: prefs))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    func modelPickerRow(prefs: ClaudeWeeklyCyclePreferences, detectedPath: String?) -> some View {
        let options = viewModel.availableClaudeActivationModels
        let isLoading = viewModel.recapModelCatalog.isLoadingAgyModels
        return LabeledContent {
            HStack(spacing: 6) {
                Picker("", selection: preferredModelBinding) {
                    Text(L10n.tr("自动选择最经济模型（推荐）", en: "Auto · Lowest Cost (Recommended)"))
                        .tag("")
                    ForEach(options) { option in
                        Text(option.displayName).tag(option.id)
                    }
                    if !prefs.preferredModelId.isEmpty,
                       !options.contains(where: { $0.id == prefs.preferredModelId }) {
                        Text(prefs.preferredModelId).tag(prefs.preferredModelId)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                Button {
                    viewModel.refreshRecapAgyModels(force: true)
                } label: {
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 16, height: 16)
                    }
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .disabled(isLoading || detectedPath == nil)
                .help(
                    detectedPath == nil
                        ? L10n.tr("未检测到 agy CLI，暂无法刷新", en: "agy CLI not detected")
                        : L10n.tr("刷新可用 Claude 模型列表", en: "Refresh available Claude models")
                )
            }
        } label: {
            Text(L10n.tr("唤醒模型", en: "Probe Model"))
            Text(
                L10n.tr(
                    "发送内容仅 \"hi\"（低思考档位），用完自动删除临时对话",
                    en: "Sends only \"hi\" (low effort) and deletes the temp chat immediately"
                )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    func manualActionRow(status: ClaudeWeeklyCycleStatus, detectedPath: String?) -> some View {
        let isActivating: Bool = {
            if case .activating = status { return true }
            return false
        }()
        let isActive: Bool = {
            if case .active = status { return true }
            return false
        }()
        let buttonTitle = isActive
            ? L10n.tr("周期已激活", en: "Cycle Active")
            : L10n.tr("立即激活一次", en: "Activate Now")

        return LabeledContent {
            Button(buttonTitle) {
                viewModel.triggerManualClaudeWeeklyCycleActivation()
            }
            .controlSize(.small)
            .disabled(detectedPath == nil || isActivating || isActive)
        } label: {
            Text("Antigravity CLI (agy)")
            if let detectedPath {
                Text(L10n.tr("已就绪 · 点击可立即手动触发一次唤醒", en: "Ready · Click to run a manual probe"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(detectedPath)
            } else {
                Text(L10n.tr("未找到 agy CLI，安装后将自动生效", en: "agy CLI not found; activates once installed"))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    func statusBadgeInfo(for status: ClaudeWeeklyCycleStatus) -> (title: String, isPositive: Bool) {
        switch status {
        case .disabled:
            return (L10n.tr("已关闭", en: "Off"), false)
        case .waitingForQuota:
            return (L10n.tr("等待配额", en: "Waiting"), true)
        case .noClaudeBucket:
            return (L10n.tr("无 Claude 桶", en: "No Bucket"), false)
        case .active:
            return (L10n.tr("周期进行中", en: "Active"), true)
        case .inactivePending:
            return (L10n.tr("待激活", en: "Inactive"), false)
        case .activating:
            return (L10n.tr("唤醒中…", en: "Activating…"), true)
        case .cooldownAfterActivation:
            return (L10n.tr("已发送探测", en: "Probe Sent"), true)
        case .failed:
            return (L10n.tr("激活失败", en: "Failed"), false)
        }
    }

    func statusSubtitle(for status: ClaudeWeeklyCycleStatus, prefs: ClaudeWeeklyCyclePreferences) -> String {
        switch status {
        case .disabled:
            return L10n.tr("已暂停自动探测，不会向 Claude 发送任何请求", en: "Paused; no requests will be sent to Claude")
        case .waitingForQuota:
            return L10n.tr("正在等待 Antigravity 配额数据同步…", en: "Waiting for Antigravity quota sync…")
        case .noClaudeBucket:
            return L10n.tr("当前账号配额中未返回 Claude / 3P 周额度桶", en: "No Claude / 3P weekly bucket found in quota")
        case .active(let resetISO, let remainingPct):
            let pctText = String(format: "%.0f%%", remainingPct)
            let countdown = TelemetryCopyFormatter.formatQuotaResetCountdown(resetTimeISO: resetISO)
            if !countdown.isEmpty {
                return L10n.tr("剩余 \(pctText) · \(countdown)后重置", en: "\(pctText) left · resets in \(countdown)")
            }
            return L10n.tr("已进入 7 天周周期 · 剩余 \(pctText)", en: "7-day cycle active · \(pctText) left")
        case .inactivePending:
            return appendLastActivationNote(
                L10n.tr("检测到周周期尚未开启，将在条件满足后自动唤醒", en: "Weekly cycle not started; will activate automatically"),
                prefs: prefs
            )
        case .activating(let modelId):
            let target = modelId.isEmpty ? "Claude" : modelId
            return L10n.tr("正在通过 \(target) 发送极简探测消息…", en: "Sending minimal probe via \(target)…")
        case .cooldownAfterActivation(let activatedAt, let modelId):
            let timeText = Self.formatShortTime(activatedAt)
            let modelText = modelId.isEmpty ? "Claude" : modelId
            return L10n.tr(
                "已于 \(timeText) 通过 \(modelText) 发送探测，等待服务端同步周期",
                en: "Probed via \(modelText) at \(timeText); waiting for reset time"
            )
        case .failed(let message, _):
            return message
        }
    }

    func appendLastActivationNote(_ base: String, prefs: ClaudeWeeklyCyclePreferences) -> String {
        guard let epoch = prefs.lastActivatedAtEpochSec else { return base }
        let dateText = Self.formatShortDateTime(Date(timeIntervalSince1970: epoch))
        let model = prefs.lastActivatedModelId ?? "Claude"
        return L10n.tr("\(base) · 上次：\(dateText)（\(model)）", en: "\(base) · Last: \(dateText) (\(model))")
    }

    static func formatShortTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    static func formatShortDateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    var enabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.claudeWeeklyCyclePreferences.isEnabled },
            set: { viewModel.setClaudeWeeklyCycleEnabled($0) }
        )
    }

    var preferredModelBinding: Binding<String> {
        Binding(
            get: { viewModel.claudeWeeklyCyclePreferences.preferredModelId },
            set: { viewModel.setClaudeWeeklyCyclePreferredModel($0) }
        )
    }
}
