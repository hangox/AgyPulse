import AgyPulseCore
import SwiftUI

/// 设置页顶部「全部默认 / Antigravity / ChatGPT」作用域切换与独立配置状态控制条
struct SettingsHostScopeHeaderView: View {
    @Binding var selectedScope: HostPreferenceScope
    let customOverrideHosts: Set<ComposerHostProfile>
    let isSelectedHostOverridden: Bool
    let targetSummaryZh: String
    let targetSummaryEn: String
    let onEnableOverride: (ComposerHostProfile) -> Void
    let onResetToDefault: (ComposerHostProfile) -> Void

    var body: some View {
        Section {
            Picker(L10n.tr("配置对象", en: "Scope"), selection: $selectedScope) {
                ForEach(HostPreferenceScope.allCases) { scope in
                    Text(scopeTitle(for: scope)).tag(scope)
                }
            }
            .pickerStyle(.segmented)

            statusBanner
        } footer: {
            Text(
                L10n.tr(
                    "自定义宠物与皮肤素材库全局共享，可为不同宿主分别挑选不同萌宠与尺寸；"
                        + "选中具体宿主后直接改动任意设置也会自动开启独立配置。",
                    en: "Custom pet and skin libraries are shared globally so each host can pick its own pet and size. "
                        + "Changing any setting under a specific host automatically enables its override."
                )
            )
        }
    }
}

private extension SettingsHostScopeHeaderView {
    func scopeTitle(for scope: HostPreferenceScope) -> String {
        switch scope {
        case .globalDefault:
            return scope.displayTitle
        case .host(let host):
            return customOverrideHosts.contains(host) ? "\(host.displayName) •" : host.displayName
        }
    }

    @ViewBuilder
    var statusBanner: some View {
        switch selectedScope {
        case .globalDefault:
            globalBanner
        case .host(let host):
            hostBanner(for: host)
        }
    }

    var globalBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: customOverrideHosts.isEmpty ? "arrow.triangle.branch" : "square.split.2x1")
                .font(.caption)
                .foregroundStyle(.secondary)
            if customOverrideHosts.isEmpty {
                Text(
                    L10n.tr(
                        "当前所有宿主共用这份\(targetSummaryZh)配置（修改将同步到 Antigravity 与 ChatGPT）",
                        en: "Shared across all hosts (changes apply to both Antigravity and ChatGPT \(targetSummaryEn))"
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
                let names = ComposerHostProfile.allCases
                    .filter { customOverrideHosts.contains($0) }
                    .map(\.displayName)
                    .joined(separator: "、")
                Text(
                    L10n.tr(
                        "\(names) 当前使用独立配置，其余宿主跟随默认；切换上方标签可分别调整",
                        en: "\(names) currently uses custom overrides; other hosts follow Global Default"
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    func hostBanner(for host: ComposerHostProfile) -> some View {
        HStack(spacing: 8) {
            if isSelectedHostOverridden {
                Image(systemName: "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Text(
                    L10n.tr(
                        "已启用 \(host.displayName) 独立\(targetSummaryZh)配置，以下修改仅对 \(host.displayName) 生效",
                        en: "Custom \(targetSummaryEn) override active for \(host.displayName)"
                    )
                )
                .font(.caption)
                .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Button(L10n.tr("恢复跟随默认", en: "Follow Default")) {
                    onResetToDefault(host)
                }
                .controlSize(.small)
            } else {
                Image(systemName: "link")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(
                    L10n.tr(
                        "当前跟随「全部默认」，直接修改下方任意项即可为 \(host.displayName) 独立配置",
                        en: "Currently following All (Default); edit any option below to customize \(host.displayName)"
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button(L10n.tr("立即独立配置", en: "Customize")) {
                    onEnableOverride(host)
                }
                .controlSize(.small)
            }
        }
    }
}
