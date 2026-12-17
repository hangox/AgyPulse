import AgyPulseCore
import SwiftUI

/// 「窗口大宠物」独立设置分栏：可视化形象卡片选择 + 停靠方位 + 尺寸 + 交互反应 + 自定义皮肤创作指南
struct SettingsCornerPetPaneView: View {
    @Binding var selectedScope: HostPreferenceScope
    @State private var coordinator = CornerPetCoordinator.shared
    @State private var isQuickImportSheetPresented = false

    init(selectedScope: Binding<HostPreferenceScope> = .constant(.globalDefault)) {
        self._selectedScope = selectedScope
    }

    private static let cardColumns = [
        GridItem(.adaptive(minimum: 122, maximum: 156), spacing: 10),
    ]

    var body: some View {
        let prefs = coordinator.preferences(for: selectedScope)

        Form {
            hostScopeHeaderSection
            petEnableAndGallerySection(for: prefs)

            if prefs.isEnabled {
                dockAndSizeSection(for: prefs)
                interactionTogglesSection
                quickActionsSection(for: prefs)
            }

            SettingsCornerPetCustomGuideView(
                coordinator: coordinator,
                onOpenQuickImport: { isQuickImportSheetPresented = true }
            )
        }
        .formStyle(.grouped)
        .animation(.easeInOut(duration: 0.18), value: prefs.isEnabled)
        .sheet(isPresented: $isQuickImportSheetPresented) {
            SettingsCornerPetQuickImportSheet(coordinator: coordinator, targetScope: selectedScope)
        }
    }
}

private extension SettingsCornerPetPaneView {
    var hostScopeHeaderSection: some View {
        let isOverridden = selectedScope.hostProfile.map { coordinator.hasCustomOverride(for: $0) } ?? false
        return SettingsHostScopeHeaderView(
            selectedScope: $selectedScope,
            customOverrideHosts: coordinator.customOverrideHosts,
            isSelectedHostOverridden: isOverridden,
            targetSummaryZh: "大宠物",
            targetSummaryEn: "Corner Pet",
            onEnableOverride: { coordinator.enableCustomOverride(for: $0) },
            onResetToDefault: { coordinator.clearCustomOverride(for: $0) }
        )
    }

    var enableSubtitleText: String {
        switch selectedScope {
        case .globalDefault:
            return L10n.tr(
                "趴在 Antigravity 与 ChatGPT 窗沿或侧边陪你编程，透明区域鼠标 100% 穿透",
                en: "Rests on Antigravity and ChatGPT window edges with click-through transparency"
            )
        case .host(let host):
            return L10n.tr(
                "趴在 \(host.displayName) 窗沿或侧边陪你编程，透明区域鼠标 100% 穿透",
                en: "Rests on \(host.displayName) window edge with click-through transparency"
            )
        }
    }

    func petEnableAndGallerySection(for prefs: CornerPetPreferences) -> some View {
        Section {
            Toggle(isOn: enabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("启用窗口大宠物", en: "Enable Window Corner Pet"))
                    Text(enableSubtitleText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if prefs.isEnabled {
                let pets = coordinator.allPetSpecs
                LazyVGrid(columns: Self.cardColumns, spacing: 10) {
                    ForEach(pets) { spec in
                        petGalleryCard(for: spec, isSelected: prefs.selectedPet.rawValue == spec.id)
                    }
                    SettingsCornerPetCreateCardView {
                        isQuickImportSheetPresented = true
                    }
                }
                .padding(.vertical, 4)

                if !coordinator.customSkinIssues.isEmpty {
                    customSkinIssuesBanner
                }
            }
        } header: {
            Text(L10n.tr("萌宠形象", en: "Pet Companion"))
        } footer: {
            Text(
                L10n.tr(
                    "完全基于 Core Animation GPU 图层合成，窗口隐藏、被完全遮挡或息屏时自动降至 0 FPS。",
                    en: "Hardware-composited via Core Animation; drops to 0 FPS when hidden, occluded, or asleep."
                )
            )
        }
    }

    func petGalleryCard(for spec: CornerPetRigSpec, isSelected: Bool) -> some View {
        let kind = CornerPetKind(rawValue: spec.id) ?? .goldenCat
        return SettingsCornerPetCardView(
            spec: spec,
            isSelected: isSelected,
            onSelect: { coordinator.setSelectedPet(kind, for: selectedScope) },
            onRevealInFinder: spec.isCustomSkin ? { coordinator.revealCustomSkinInFinder(id: spec.id) } : nil,
            onTrash: spec.isCustomSkin ? { try? coordinator.trashCustomSkin(id: spec.id) } : nil
        )
    }

    var customSkinIssuesBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(coordinator.customSkinIssues) { issue in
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

    func dockAndSizeSection(for prefs: CornerPetPreferences) -> some View {
        Section {
            Picker(L10n.tr("停靠位置", en: "Dock Position"), selection: dockPositionBinding) {
                ForEach(CornerPetDockPosition.allCases) { pos in
                    Label(pos.displayTitle, systemImage: pos.symbolName).tag(pos)
                }
            }
            .pickerStyle(.menu)

            petScaleSliderRow(for: prefs)
        } header: {
            Text(L10n.tr("停靠与大小", en: "Placement & Size"))
        } footer: {
            Text(
                L10n.tr(
                    "自动按 顶沿 → 右外侧 → 左外侧 → 左下角 选位；左右外侧支持上下拖动调节高度",
                    en: "Auto selects Top → Right Outer → Left Outer → Bottom-Left; "
                        + "drag vertically on left or right edges to adjust height."
                )
            )
        }
    }

    func petScaleSliderRow(for prefs: CornerPetPreferences) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent {
                HStack(spacing: 8) {
                    if abs(prefs.effectiveScale - CornerPetPreferences.defaultScale) > 0.01 {
                        Button("100%") {
                            coordinator.resetScale(for: selectedScope)
                        }
                        .controlSize(.mini)
                    }
                    Slider(
                        value: scaleBinding,
                        in: CornerPetPreferences.minScale ... CornerPetPreferences.maxScale,
                        onEditingChanged: { editing in
                            if !editing {
                                coordinator.persistPreferences()
                            }
                        }
                    )
                    .frame(width: 130)

                    Text(CornerPetPreferences.formatScalePercent(prefs.effectiveScale))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
            } label: {
                Text(L10n.tr("萌宠大小", en: "Pet Size"))
                Text(
                    L10n.tr(
                        "60% ~ 160% 无级调节，拖动滑块实时预览",
                        en: "Continuously adjust between 60% and 160% with live preview"
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                Spacer()
                ForEach(CornerPetPreferences.scalePresets, id: \.self) { preset in
                    let isSelected = abs(prefs.effectiveScale - preset) < 0.01
                    Button(CornerPetPreferences.formatScalePercent(preset)) {
                        coordinator.setScale(preset, persist: true, for: selectedScope)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                    .tint(isSelected ? .accentColor : nil)
                }
            }
        }
    }

    var interactionTogglesSection: some View {
        Section(L10n.tr("互动反应", en: "Interactive Behaviors")) {
            Toggle(isOn: typingReactionBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("打字互动跟拍", en: "Typing Rhythm Reaction"))
                    Text(
                        L10n.tr(
                            "敲击键盘时左右爪交替跟拍并轻颤耳朵，回车亮眼点头（绝不记录按键内容）",
                            en: "Paws tap along with keystrokes and ears twitch without recording characters"
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: eyeTrackingBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("鼠标眼神追踪与轻抚", en: "Eye Tracking & Head Patting"))
                    Text(
                        L10n.tr(
                            "目光跟随指针转动，在头顶轻划或点击会探出撒娇眯眼笑",
                            en: "Eyes follow the pointer; stroking or clicking its head triggers happy squints"
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: avoidControlsBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("鼠标靠近缩回避让", en: "Shy Edge Avoidance"))
                    Text(
                        L10n.tr(
                            "鼠标靠近宠物所在区域或角落按钮时害羞缩回墙后并穿透点击，悬停耳尖可唤醒",
                            en: "Shyly ducks behind the edge and passes clicks through when hovering nearby"
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    func quickActionsSection(for prefs: CornerPetPreferences) -> some View {
        Section(L10n.tr("即时试玩", en: "Quick Actions")) {
            LabeledContent {
                HStack(spacing: 8) {
                    Button(L10n.tr("摸摸头", en: "Pat Head")) {
                        coordinator.patHead(for: selectedScope)
                    }
                    Button(L10n.tr("试看完成庆祝", en: "Preview Celebration")) {
                        coordinator.triggerCompletedPatrol(for: selectedScope)
                    }
                    Button(
                        coordinator.isSleeping
                            ? L10n.tr("叫醒它", en: "Wake Up")
                            : L10n.tr("哄睡打盹", en: "Nap Time")
                    ) {
                        coordinator.toggleSleep(for: selectedScope)
                    }
                }
                .controlSize(.small)
            } label: {
                Text(L10n.tr("动作预览", en: "Trigger Action"))
                Text(
                    L10n.tr(
                        "也可以直接在桌面大宠物身上右击打开快捷菜单",
                        en: "You can also right-click the pet directly for quick controls"
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    var enabledBinding: Binding<Bool> {
        Binding(
            get: { coordinator.preferences(for: selectedScope).isEnabled },
            set: { coordinator.setEnabled($0, for: selectedScope) }
        )
    }

    var dockPositionBinding: Binding<CornerPetDockPosition> {
        Binding(
            get: { coordinator.preferences(for: selectedScope).dockPosition },
            set: { coordinator.setDockPosition($0, for: selectedScope) }
        )
    }

    var scaleBinding: Binding<Double> {
        Binding(
            get: { coordinator.preferences(for: selectedScope).effectiveScale },
            set: { coordinator.setScale($0, persist: false, for: selectedScope) }
        )
    }

    var eyeTrackingBinding: Binding<Bool> {
        Binding(
            get: { coordinator.preferences(for: selectedScope).eyeTrackingEnabled },
            set: { coordinator.setEyeTrackingEnabled($0, for: selectedScope) }
        )
    }

    var avoidControlsBinding: Binding<Bool> {
        Binding(
            get: { coordinator.preferences(for: selectedScope).avoidWindowCornerControls },
            set: { coordinator.setAvoidWindowCornerControls($0, for: selectedScope) }
        )
    }

    var typingReactionBinding: Binding<Bool> {
        Binding(
            get: { coordinator.preferences(for: selectedScope).typingReactionEnabled },
            set: { coordinator.setTypingReactionEnabled($0, for: selectedScope) }
        )
    }
}
