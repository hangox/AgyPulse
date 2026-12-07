import AgyPulseCore
import SwiftUI

/// 「窗口大宠物」独立设置分栏：可视化形象卡片选择 + 停靠方位 + 尺寸 + 交互反应与即时试玩
struct SettingsCornerPetPaneView: View {
    @State private var coordinator = CornerPetCoordinator.shared

    private static let cardColumns = [
        GridItem(.adaptive(minimum: 122, maximum: 156), spacing: 10),
    ]

    var body: some View {
        let prefs = coordinator.preferences

        Form {
            petEnableAndGallerySection(for: prefs)

            if prefs.isEnabled {
                dockAndSizeSection(for: prefs)
                interactionTogglesSection
                quickActionsSection(for: prefs)
            }
        }
        .formStyle(.grouped)
        .animation(.easeInOut(duration: 0.18), value: prefs.isEnabled)
    }
}

private extension SettingsCornerPetPaneView {
    func petEnableAndGallerySection(for prefs: CornerPetPreferences) -> some View {
        Section {
            Toggle(isOn: enabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("启用窗口大宠物", en: "Enable Window Corner Pet"))
                    Text(
                        L10n.tr(
                            "趴在 Antigravity 窗沿或侧边陪你编程，透明区域鼠标 100% 穿透",
                            en: "Rests on the Antigravity window ledge or side edge with click-through transparency"
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            if prefs.isEnabled {
                LazyVGrid(columns: Self.cardColumns, spacing: 10) {
                    ForEach(CornerPetKind.allCases) { kind in
                        petGalleryCard(for: kind, isSelected: prefs.selectedPet == kind)
                    }
                }
                .padding(.vertical, 4)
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

    func petGalleryCard(for kind: CornerPetKind, isSelected: Bool) -> some View {
        let visual = CornerPetAssetLoader.shared.loadVisual(for: kind)
        let supportsSideWall = visual.spec.sidePeek != nil

        return Button {
            coordinator.setSelectedPet(kind)
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Image(nsImage: visual.bodyImage)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(height: 62)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 6)

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(SemanticTokens.accent)
                    }
                }

                Text(kind.displayTitle)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if supportsSideWall {
                    Text(L10n.tr("侧边扶墙版", en: "Side Wall Peek"))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(SemanticTokens.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(SemanticTokens.accent.opacity(0.12), in: Capsule())
                } else {
                    Text(" ")
                        .font(.caption2)
                        .padding(.vertical, 1.5)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(cardBackground(isSelected: isSelected))
            .overlay(cardBorder(isSelected: isSelected))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    func cardBackground(isSelected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(isSelected ? SemanticTokens.accent.opacity(0.10) : Color.primary.opacity(0.035))
    }

    func cardBorder(isSelected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(
                isSelected ? SemanticTokens.accent : Color.primary.opacity(0.08),
                lineWidth: isSelected ? 1.5 : 0.75
            )
    }

    func dockAndSizeSection(for prefs: CornerPetPreferences) -> some View {
        Section {
            Picker(L10n.tr("停靠位置", en: "Dock Position"), selection: dockPositionBinding) {
                ForEach(CornerPetDockPosition.allCases) { pos in
                    Label(pos.displayTitle, systemImage: pos.symbolName).tag(pos)
                }
            }
            .pickerStyle(.menu)

            if prefs.dockPosition == .auto {
                Picker(
                    L10n.tr("顶沿无空间时回退位置", en: "Auto Fallback When Top Tight"),
                    selection: autoFallbackEdgeBinding
                ) {
                    ForEach(CornerPetAutoFallbackEdge.allCases) { fallback in
                        Label(fallback.displayTitle, systemImage: fallback.symbolName).tag(fallback)
                    }
                }
                .pickerStyle(.menu)
            }

            petScaleSliderRow(for: prefs)
        } header: {
            Text(L10n.tr("停靠与大小", en: "Placement & Size"))
        } footer: {
            Text(
                L10n.tr(
                    "处于左右侧边或左下角时，按住大宠物可上下拖动调高，横向拖过窗口中线或拖向顶沿/左下角可快捷换边。",
                    en: "Drag along left or right edges to adjust height, "
                        + "or drag across center, top edge, or bottom-left to switch docks."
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
                            coordinator.resetScale()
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
                        coordinator.setScale(preset, persist: true)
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
                        coordinator.patHead()
                    }
                    Button(L10n.tr("试看完成庆祝", en: "Preview Celebration")) {
                        coordinator.triggerCompletedPatrol()
                    }
                    Button(
                        coordinator.isSleeping
                            ? L10n.tr("叫醒它", en: "Wake Up")
                            : L10n.tr("哄睡打盹", en: "Nap Time")
                    ) {
                        coordinator.toggleSleep()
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
        Binding(get: { coordinator.preferences.isEnabled }, set: { coordinator.setEnabled($0) })
    }

    var dockPositionBinding: Binding<CornerPetDockPosition> {
        Binding(get: { coordinator.preferences.dockPosition }, set: { coordinator.setDockPosition($0) })
    }

    var autoFallbackEdgeBinding: Binding<CornerPetAutoFallbackEdge> {
        Binding(get: { coordinator.preferences.autoFallbackEdge }, set: { coordinator.setAutoFallbackEdge($0) })
    }

    var scaleBinding: Binding<Double> {
        Binding(get: { coordinator.preferences.effectiveScale }, set: { coordinator.setScale($0, persist: false) })
    }

    var eyeTrackingBinding: Binding<Bool> {
        Binding(get: { coordinator.preferences.eyeTrackingEnabled }, set: { coordinator.setEyeTrackingEnabled($0) })
    }

    var avoidControlsBinding: Binding<Bool> {
        Binding(
            get: { coordinator.preferences.avoidWindowCornerControls },
            set: { coordinator.setAvoidWindowCornerControls($0) }
        )
    }

    var typingReactionBinding: Binding<Bool> {
        Binding(
            get: { coordinator.preferences.typingReactionEnabled },
            set: { coordinator.setTypingReactionEnabled($0) }
        )
    }
}
