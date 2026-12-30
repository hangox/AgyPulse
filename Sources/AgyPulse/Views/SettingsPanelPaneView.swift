import AgyPulseCore
import SwiftUI

/// 「展开面板」设置分栏：实时液态玻璃预览舞台 + 4 卡材质选择器 + 缩放与移开淡化控制
struct SettingsPanelPaneView: View {
    let viewModel: OverlayViewModel
    @State private var simulateLeaveHover = false
    @State private var previewDarkHost: Bool

    init(viewModel: OverlayViewModel) {
        self.viewModel = viewModel
        self._previewDarkHost = State(initialValue: viewModel.resolvedDarkBackdrop)
    }

    var body: some View {
        Form {
            UnifiedModeToggle(viewModel: viewModel)
            Section {
                SettingsPanelLivePreviewStage(
                    preferences: viewModel.dropletPreferences,
                    simulateLeaveHover: $simulateLeaveHover,
                    previewDarkHost: $previewDarkHost
                )
            }

            Section {
                SettingsGlassIntensityCardGrid(
                    selectedIntensity: viewModel.dropletPreferences.glassIntensity,
                    isDarkHost: previewDarkHost
                ) { intensity in
                    viewModel.setGlassIntensity(intensity)
                }
            } header: {
                Text(L10n.tr("液态玻璃质感", en: "Liquid Glass Style"))
            } footer: {
                Text(viewModel.dropletPreferences.glassIntensity.detailDescription)
            }

            sizeAndOpacitySection
            desktopPreviewSection
        }
        .formStyle(.grouped)
    }
}

extension SettingsPanelPaneView {
    var sizeAndOpacitySection: some View {
        Section(L10n.tr("尺寸与闲置透明度", en: "Size & Idle Opacity")) {
            LabeledContent {
                HStack(spacing: 8) {
                    if abs(viewModel.dropletPreferences.hudScale - DropletDisplayPreferences.defaultHudScale) > 0.01 {
                        Button("100%") {
                            viewModel.resetHudScale()
                        }
                        .controlSize(.mini)
                    }
                    Slider(
                        value: hudScaleBinding,
                        in: DropletDisplayPreferences.minHudScale ... DropletDisplayPreferences.maxHudScale
                    )
                    .frame(width: 120)

                    Text(
                        DropletDisplayPreferences.formatScalePercent(
                            viewModel.dropletPreferences.hudScale
                        )
                    )
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)
                }
            } label: {
                Text(L10n.tr("展开面板缩放", en: "Panel Scale"))
                Text(
                    L10n.tr(
                        "整体等比缩放，也可拖动面板远离水滴的外角调整",
                        en: "Scales proportionally; you can also drag the panel's outer corner"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LabeledContent {
                HStack(spacing: 8) {
                    if abs(viewModel.dropletPreferences.hudHeight - DropletDisplayPreferences.defaultHudHeight) > 0.5 {
                        Button(L10n.tr("默认", en: "Default")) {
                            viewModel.resetHudHeight()
                        }
                        .controlSize(.mini)
                    }
                    Slider(
                        value: hudHeightBinding,
                        in: DropletDisplayPreferences.minHudHeight ... DropletDisplayPreferences.maxHudHeight
                    )
                    .frame(width: 120)

                    Text(
                        DropletDisplayPreferences.formatHudHeight(
                            viewModel.dropletPreferences.hudHeight
                        )
                    )
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
                }
            } label: {
                Text(L10n.tr("展开面板长度", en: "Panel Height"))
                Text(
                    L10n.tr(
                        "拉长可查看更多步骤，也可直接拖动展开面板顶部/底部边缘调整",
                        en: "Increase to view more steps, or drag the top/bottom panel edge"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LabeledContent {
                HStack(spacing: 8) {
                    Slider(
                        value: inactivePanelOpacityBinding,
                        in: DropletDisplayPreferences.minInactivePanelOpacity ... 1.0
                    )
                    .frame(width: 120)

                    Text(
                        DropletDisplayPreferences.formatOpacityPercent(
                            viewModel.dropletPreferences.inactivePanelOpacity
                        )
                    )
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)
                }
            } label: {
                Text(L10n.tr("鼠标移开透明度", en: "Inactive Opacity"))
                Text(
                    L10n.tr(
                        "移出展开面板后自动淡化减少遮挡，移回即刻恢复",
                        en: "Fades when pointer leaves to reduce obstruction; restores on hover"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    var desktopPreviewSection: some View {
        Section(L10n.tr("桌面实景", en: "Desktop Preview")) {
            LabeledContent {
                Button(L10n.tr("展开预览", en: "Show Preview")) {
                    viewModel.presentLivePreviewPanelForSettings()
                }
                .controlSize(.small)
            } label: {
                Text(L10n.tr("实时桌面预览", en: "Live Desktop Preview"))
                Text(
                    L10n.tr(
                        "临时在桌面展开大面板观察当前背景效果，关闭设置后自动还原",
                        en: "Temporarily expands the panel on desktop; restores when Settings closes"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    var hudScaleBinding: Binding<Double> {
        Binding(
            get: { viewModel.dropletPreferences.hudScale },
            set: { viewModel.setHudScale($0) }
        )
    }

    var hudHeightBinding: Binding<Double> {
        Binding(
            get: { viewModel.dropletPreferences.hudHeight },
            set: { viewModel.setHudHeight($0) }
        )
    }

    var inactivePanelOpacityBinding: Binding<Double> {
        Binding(
            get: { viewModel.dropletPreferences.inactivePanelOpacity },
            set: { newValue in
                simulateLeaveHover = true
                viewModel.setInactivePanelOpacity(newValue)
            }
        )
    }
}
