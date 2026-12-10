import AgyPulseCore
import SwiftUI

/// 「状态条」设置分栏：屋顶萌宠、完成庆祝动作与开放式自定义宠物管理
extension SettingsStatusBarPaneView {
    var petSection: some View {
        let petCompanion = viewModel.dropletPreferences.statusBarPetCompanion
        let activeCustom = viewModel.activeCustomPet
        let isPetActive = petCompanion.isEnabled || activeCustom != nil
        let celebrationStyle = viewModel.dropletPreferences.statusBarPetCelebrationStyle
        let dailyStats = viewModel.petDailyStats
        let activeName = activeCustom?.shortName ?? petCompanion.shortTitle
        let activeSubtitle = activeCustom?.subtitle ?? petCompanion.subtitle

        return Section {
            Toggle(isOn: statusBarPetEnabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("显示屋顶萌宠", en: "Show Rooftop Pet"))
                    Text(
                        L10n.tr(
                            "独立控制屋顶宠物显隐，会自动记住上次选中的品种"
                                + "（支持单击摸头、悬停撸毛、双击喂食、拖拽与右键）",
                            en: "Toggle pet visibility & remember last pick (click, stroke, double-click treat, drag)"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if isPetActive {
                HStack(spacing: 6) {
                    Image(systemName: "heart.fill")
                        .font(.caption2)
                        .foregroundStyle(.pink)
                    Text(
                        L10n.tr(
                            "\(activeName) · 今日已互动 \(dailyStats.totalInteractions) 次"
                                + "（摸头 \(dailyStats.petCount) · 零食 \(dailyStats.treatCount)）",
                            en: "\(activeName) · \(dailyStats.totalInteractions) interactions today"
                                + " (\(dailyStats.petCount) pats · \(dailyStats.treatCount) treats)"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                petScaleSliderRow
                swarmPetToggleRow

                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("屋顶萌宠伴侣（13 只官方 + 自定义）", en: "Rooftop Pet Companion (13 Built-in + Custom)"))
                    SettingsStatusBarPetPickerGrid(
                        selectedCompanion: petCompanion,
                        selectedCustomPetId: activeCustom?.id,
                        customPets: viewModel.customPets,
                        renderStyle: .defaultStyle,
                        aobaiPullMode: viewModel.dropletPreferences.aobaiSleighPullMode,
                        isDarkHost: previewDarkHost,
                        onSelect: { viewModel.setStatusBarPetCompanion($0) },
                        onSelectCustom: { viewModel.selectCustomPet(id: $0.id) },
                        onEditCustom: { petEditorDraft = .editing($0) },
                        onCreateCustom: { openNewCustomPetDraft() }
                    )
                    Text(activeSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if activeCustom == nil && petCompanion == .aobaiSleigh {
                    let pullMode = viewModel.dropletPreferences.aobaiSleighPullMode
                    VStack(alignment: .leading, spacing: 6) {
                        Picker(L10n.tr("鳌拜牵引模式", en: "Aobai Pull Mode"), selection: aobaiPullModeBinding) {
                            ForEach(AobaiSleighPullMode.allCases) { mode in
                                Text(mode.shortTitle).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        Text(pullMode.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Picker(L10n.tr("任务完成庆祝动作", en: "Task Completion Celebration"), selection: celebrationStyleBinding) {
                        ForEach(ComposerStatusBarPetCelebrationStyle.allCases) { style in
                            Text(style.shortTitle).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(celebrationStyle.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                customPetToolbarRow(activeCustom: activeCustom, petCompanion: petCompanion)

                if !viewModel.customPetIssues.isEmpty {
                    customPetIssuesBanner
                }
            }
        } header: {
            Text(L10n.tr("屋顶萌宠", en: "Rooftop Pet"))
        } footer: {
            Text(
                L10n.tr(
                    "所选萌宠直接踩在状态条玻璃顶缘陪你写代码，待机打盹、调工具拍击、任务完成撒花庆祝；"
                        + "将角色放到 ~/.config/agypulse/pets/<pet-id>/pet.json 即可热重载。",
                    en: "Runs along the glass roof, celebrates finished tasks, and hot-reloads custom pets from ~/.config/agypulse/pets/."
                )
            )
        }
        .animation(.easeInOut(duration: 0.18), value: isPetActive)
    }

    private func customPetToolbarRow(
        activeCustom: CustomPetDefinition?,
        petCompanion: ComposerStatusBarPetCompanion
    ) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                Button(L10n.tr("+ 新建", en: "+ New")) {
                    openNewCustomPetDraft()
                }
                if activeCustom != nil || petCompanion.isEnabled {
                    Button(L10n.tr("克隆当前", en: "Clone")) {
                        cloneCurrentPet(activeCustom: activeCustom, petCompanion: petCompanion)
                    }
                }
                Button(L10n.tr("打开目录", en: "Folder")) {
                    viewModel.openCustomPetsDirectory()
                }
                Button(didCopyPetPrompt ? L10n.tr("已复制", en: "Copied") : L10n.tr("AI 造宠提示词", en: "AI Prompt")) {
                    handleCopyPetAIPrompt()
                }
                Button(L10n.tr("重载", en: "Reload")) {
                    viewModel.reloadCustomPets()
                }
            }
            .controlSize(.small)
        } label: {
            Text(L10n.tr("开放式自定义宠物", en: "Open Custom Pets"))
            Text("~/.config/agypulse/pets/")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var customPetIssuesBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(viewModel.customPetIssues, id: \.folderName) { issue in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("\(issue.folderName): \(issue.message)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var petScaleSliderRow: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if abs(viewModel.dropletPreferences.statusBarPetScale - DropletDisplayPreferences.defaultStatusBarPetScale) > 0.01 {
                    Button("100%") {
                        viewModel.resetStatusBarPetScale()
                    }
                    .controlSize(.mini)
                }
                Slider(
                    value: statusBarPetScaleBinding,
                    in: DropletDisplayPreferences.minStatusBarPetScale ... DropletDisplayPreferences.maxStatusBarPetScale,
                    onEditingChanged: { editing in
                        if !editing {
                            viewModel.persistStatusBarPreferences()
                        }
                    }
                )
                .frame(width: 120)

                Text(
                    DropletDisplayPreferences.formatStatusBarPetScalePercent(
                        viewModel.dropletPreferences.statusBarPetScale
                    )
                )
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
            }
        } label: {
            Text(L10n.tr("屋顶萌宠大小", en: "Rooftop Pet Size"))
            Text(
                L10n.tr(
                    "独立放大或缩小屋顶小宠物（75% ~ 200%），拖动滑块实时预览",
                    en: "Independently resize the rooftop pet (75%-200%) with live preview while dragging"
                )
            )
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var statusBarPetSwarmEnabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.statusBarPetSwarmEnabled },
            set: { viewModel.setStatusBarPetSwarmEnabled($0) }
        )
    }

    private var swarmPetToggleRow: some View {
        Toggle(isOn: statusBarPetSwarmEnabledBinding) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("Swarm 多宠同屏互动", en: "Swarm Multi-Pet Companions"))
                Text(
                    L10n.tr(
                        "所选萌宠代表主会话，Swarm / 子代理队员会化作多只小宠物同屏陪跑互动；关闭后仅保留单个主宠",
                        en: "Your selected pet represents the main session while Swarm teammates & subagents "
                            + "join on the roof; turn off to keep a single pet"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusBarPetEnabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.statusBarPetCompanion.isEnabled || viewModel.activeCustomPet != nil },
            set: { viewModel.setStatusBarPetEnabled($0) }
        )
    }

    private var statusBarPetScaleBinding: Binding<Double> {
        Binding(
            get: { viewModel.dropletPreferences.statusBarPetScale },
            set: { viewModel.setStatusBarPetScale($0, persist: false) }
        )
    }

    private var celebrationStyleBinding: Binding<ComposerStatusBarPetCelebrationStyle> {
        Binding(
            get: { viewModel.dropletPreferences.statusBarPetCelebrationStyle },
            set: { viewModel.setStatusBarPetCelebrationStyle($0) }
        )
    }

    private var aobaiPullModeBinding: Binding<AobaiSleighPullMode> {
        Binding(
            get: { viewModel.dropletPreferences.aobaiSleighPullMode },
            set: { viewModel.setAobaiSleighPullMode($0) }
        )
    }

    private func openNewCustomPetDraft() {
        let existing = Set(viewModel.customPets.map(\.id))
        petEditorDraft = .newBlank(existingIds: existing)
    }

    private func cloneCurrentPet(
        activeCustom: CustomPetDefinition?,
        petCompanion: ComposerStatusBarPetCompanion
    ) {
        let existing = Set(viewModel.customPets.map(\.id))
        if let activeCustom {
            petEditorDraft = .cloning(customPet: activeCustom, existingIds: existing)
            return
        }
        petEditorDraft = .cloning(builtInCompanion: petCompanion, existingIds: existing)
    }

    private func handleCopyPetAIPrompt() {
        viewModel.copyCustomPetAIPrompt()
        didCopyPetPrompt = true
        petCopyFeedbackTask?.cancel()
        petCopyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            didCopyPetPrompt = false
        }
    }
}
