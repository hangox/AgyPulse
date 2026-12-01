import AgyPulseCore
import SwiftUI

/// 类 Custom GPT 表单造宠编辑器（顶置实时试玩小舞台 + 参数/Emoji/点阵 + 行为/台词）
struct SettingsCustomPetEditorSheet: View {
    let existingIds: Set<String>
    let renderStyle: ComposerStatusBarPetRenderStyle
    let defaultCelebrationStyle: ComposerStatusBarPetCelebrationStyle
    let isDarkHost: Bool
    let onSave: (CustomPetDefinition) throws -> Void
    let onDelete: ((String) throws -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State var draft: CustomPetEditorDraft
    @State var previewBridge = ComposerStatusBarPetInteractionBridge()
    @State var errorMessage: String?
    @State var confirmTrash = false

    init(
        initialDraft: CustomPetEditorDraft,
        existingIds: Set<String>,
        renderStyle: ComposerStatusBarPetRenderStyle,
        defaultCelebrationStyle: ComposerStatusBarPetCelebrationStyle,
        isDarkHost: Bool,
        onSave: @escaping (CustomPetDefinition) throws -> Void,
        onDelete: ((String) throws -> Void)?
    ) {
        self._draft = State(initialValue: initialDraft)
        self.existingIds = existingIds
        self.renderStyle = renderStyle
        self.defaultCelebrationStyle = defaultCelebrationStyle
        self.isDarkHost = isDarkHost
        self.onSave = onSave
        self.onDelete = onDelete
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            livePreviewStage
            Divider()
            editorForm
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
            }
            Divider()
            footerActions
        }
        .frame(width: 580, height: 670)
        .confirmationDialog(
            L10n.tr("将宠物配置移至废纸篓？", en: "Move custom pet to Trash?"),
            isPresented: $confirmTrash,
            titleVisibility: .visible
        ) {
            Button(L10n.tr("移至废纸篓", en: "Move to Trash"), role: .destructive) {
                performTrashDelete()
            }
            Button(L10n.tr("取消", en: "Cancel"), role: .cancel) {}
        } message: {
            Text(
                L10n.tr(
                    "宠物目录会安全移至系统废纸篓，可随时从废纸篓恢复。",
                    en: "The pet folder will be moved safely to Trash."
                )
            )
        }
    }

    private var canSave: Bool {
        let nameValid = !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let idOk = draft.idValidationError(existingIds: existingIds) == nil
        let pixelOk = draft.appearanceMode != .pixelMatrix || draft.parsedPixelSpec().isValid
        return nameValid && idOk && pixelOk
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.isNew ? L10n.tr("新建自定义宠物", en: "New Custom Pet") : L10n.tr("编辑自定义宠物", en: "Edit Custom Pet"))
                    .font(.headline)
                Text("~/.config/agypulse/pets/\(draft.petId)/pet.json")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var livePreviewStage: some View {
        let previewPet = draft.toDefinition()
        let sample = ComposerStatusBarPreviewFixtures.makeSampleSnapshot(activityState: .streaming)
        let displayModel = ComposerStatusBarEvaluator.evaluate(
            snapshot: sample,
            preferences: .defaultPreferences,
            availableWidth: 480
        )
        let bg = isDarkHost ? Color(red: 0.08, green: 0.09, blue: 0.11) : Color(red: 0.95, green: 0.96, blue: 0.98)

        return VStack(spacing: 8) {
            HStack {
                Text(L10n.tr("实时试玩舞台", en: "Live Interactive Stage"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 6) {
                    stagePlayButton(title: L10n.tr("摸头", en: "Pat"), icon: "hand.wave") {
                        previewBridge.dispatch(.petHead)
                    }
                    stagePlayButton(title: L10n.tr("投喂", en: "Treat"), icon: "heart") {
                        previewBridge.dispatch(.feedTreat)
                    }
                    stagePlayButton(title: L10n.tr("完成庆祝", en: "Celebrate"), icon: "sparkles") {
                        previewBridge.dispatch(.previewCelebration(.heavy))
                    }
                }
            }

            ComposerStatusBarContentView(
                displayModel: displayModel,
                isDarkBackdrop: isDarkHost,
                motionStyle: .plainLine,
                petCompanion: draft.species == .dog ? .husky : .orangeCat,
                customPet: previewPet,
                petRenderStyle: renderStyle,
                celebrationStyle: draft.useCustomCelebration ? draft.celebrationStyle : defaultCelebrationStyle,
                streamTps: 84.0,
                showsExternalShadow: true,
                totalBarWidth: 480,
                petInteractionBridge: previewBridge
            )
            .padding(.top, 42)
            .frame(width: 480)
            .environment(\.colorScheme, isDarkHost ? .dark : .light)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(bg)
    }

    private func stagePlayButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption2.weight(.medium))
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
    }

    private var footerActions: some View {
        HStack {
            if !draft.isNew, draft.originalId != nil, onDelete != nil {
                Button(L10n.tr("移至废纸篓", en: "Move to Trash"), role: .destructive) {
                    confirmTrash = true
                }
            }
            Spacer()
            Button(L10n.tr("取消", en: "Cancel")) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(L10n.tr("保存并启用", en: "Save & Use")) { performSave() }
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func performSave() {
        do {
            try onSave(draft.toDefinition())
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func performTrashDelete() {
        guard let originalId = draft.originalId, let onDelete else { return }
        do {
            try onDelete(originalId)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
