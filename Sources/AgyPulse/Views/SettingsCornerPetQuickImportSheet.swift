import AgyPulseCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 小白 10 秒快速导图建宠弹窗：填写名称、选/拖透明主图（可选侧探图）、深浅底预览并一键写入热加载
struct SettingsCornerPetQuickImportSheet: View {
    @Environment(\.dismiss) private var dismiss

    let coordinator: CornerPetCoordinator
    var targetScope: HostPreferenceScope = .globalDefault

    @State private var displayNameZh: String = ""
    @State private var displayNameEn: String = ""
    @State private var skinIdText: String = ""
    @State private var didManuallyEditSkinId = false
    @State private var eyeStyle: CornerPetEyeStyle = .canine
    @State private var bodyImageURL: URL?
    @State private var sidePeekImageURL: URL?
    @State private var previewImage: NSImage?
    @State private var previewDarkBackdrop = true
    @State private var isDropTargeted = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            Form {
                basicInfoSection
                artworkImportSection
            }
            .formStyle(.grouped)

            if let errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
            }

            Divider()
            footerBar
        }
        .frame(width: 470, height: 530)
    }
}

private extension SettingsCornerPetQuickImportSheet {
    var existingSkinIds: Set<String> {
        Set(coordinator.allPetSpecs.map(\.id))
    }

    var resolvedSkinId: String {
        let trimmed = skinIdText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        return CornerPetCustomSkinLoader.slugifySkinId(
            from: displayNameEn.isEmpty ? displayNameZh : displayNameEn,
            existingIds: existingSkinIds
        )
    }

    var isSkinIdValid: Bool {
        let id = resolvedSkinId
        return CornerPetCustomPaths.isValidSkinId(id) && !existingSkinIds.contains(id)
    }

    var canSubmit: Bool {
        bodyImageURL != nil
            && !displayNameZh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && isSkinIdValid
    }

    var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("快速导入大宠物皮肤", en: "Quick Import Custom Corner Pet"))
                    .font(.headline)
                Text(L10n.tr("选一张透明底 PNG 即可上墙陪伴，支持后续在目录补全侧探与骨骼", en: "Pick a transparent PNG to create a pet skin instantly"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    var basicInfoSection: some View {
        Section(L10n.tr("角色信息", en: "Pet Info")) {
            TextField(
                L10n.tr("中文名称（如：招财柴犬）", en: "Display Name (Zh)"),
                text: $displayNameZh
            )
            .onChange(of: displayNameZh) { _, newValue in
                guard !didManuallyEditSkinId else { return }
                let seed = displayNameEn.isEmpty ? newValue : displayNameEn
                skinIdText = CornerPetCustomSkinLoader.slugifySkinId(from: seed, existingIds: existingSkinIds)
            }

            TextField(
                L10n.tr("英文名称（可选，如：Lucky Shiba）", en: "English Name (Optional)"),
                text: $displayNameEn
            )
            .onChange(of: displayNameEn) { _, newValue in
                guard !didManuallyEditSkinId else { return }
                let seed = newValue.isEmpty ? displayNameZh : newValue
                skinIdText = CornerPetCustomSkinLoader.slugifySkinId(from: seed, existingIds: existingSkinIds)
            }

            LabeledContent(L10n.tr("皮肤目录 ID", en: "Skin Folder ID")) {
                TextField("custom-pet", text: $skinIdText)
                    .font(.system(.callout, design: .monospaced))
                    .frame(width: 210)
                    .onChange(of: skinIdText) { _, _ in
                        didManuallyEditSkinId = true
                    }
            }

            if !skinIdText.isEmpty && !isSkinIdValid {
                Text(
                    existingSkinIds.contains(resolvedSkinId)
                        ? L10n.tr("该 ID 与现有宠物重名，请换一个", en: "This ID conflicts with an existing pet.")
                        : L10n.tr("仅允许字母/数字开头，可含字母/数字/-/_", en: "Letters, digits, '-' and '_' only.")
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }

            Picker(L10n.tr("形象风格", en: "Species Style"), selection: $eyeStyle) {
                Text(L10n.tr("犬科 / 狗狗", en: "Canine")).tag(CornerPetEyeStyle.canine)
                Text(L10n.tr("猫科 / 猫咪", en: "Feline")).tag(CornerPetEyeStyle.feline)
            }
            .pickerStyle(.segmented)
        }
    }

    var artworkImportSection: some View {
        Section(L10n.tr("贴图素材", en: "Artwork Assets")) {
            topPreviewDropZone

            LabeledContent {
                HStack(spacing: 6) {
                    if let bodyImageURL {
                        Text(bodyImageURL.lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Button(bodyImageURL == nil ? L10n.tr("选择主图…", en: "Choose PNG…") : L10n.tr("更换…", en: "Change…")) {
                        pickImageFile { url in
                            assignBodyImage(url)
                        }
                    }
                    .controlSize(.small)
                }
            } label: {
                Text(L10n.tr("顶沿主图（必填）", en: "Top-Peek PNG (Required)"))
                Text(L10n.tr("推荐 768×512 透明底 PNG", en: "Recommended 768x512 transparent PNG"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LabeledContent {
                HStack(spacing: 6) {
                    if let sidePeekImageURL {
                        Text(sidePeekImageURL.lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Button(L10n.tr("清除", en: "Clear")) {
                            self.sidePeekImageURL = nil
                        }
                        .controlSize(.small)
                    }
                    Button(sidePeekImageURL == nil ? L10n.tr("添加侧探图…", en: "Add Side-Peek…") : L10n.tr("更换…", en: "Change…")) {
                        pickImageFile { url in
                            sidePeekImageURL = url
                            errorMessage = nil
                        }
                    }
                    .controlSize(.small)
                }
            } label: {
                Text(L10n.tr("侧边探头图（可选）", en: "Side-Peek PNG (Optional)"))
                Text(L10n.tr("推荐 512×512 透明 PNG，添加后自动解锁 Tier 2 歪头侧探", en: "512x512 transparent PNG for dedicated side-edge peek"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    var topPreviewDropZone: some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(previewDarkBackdrop ? Color(white: 0.14) : Color(white: 0.94))

                if let previewImage {
                    VStack(spacing: 0) {
                        Spacer(minLength: 6)
                        Image(nsImage: previewImage)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(height: 82)
                    }
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.45))
                            .frame(height: 1)
                            .padding(.bottom, 8)
                    }
                } else {
                    VStack(spacing: 5) {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 22))
                            .foregroundStyle(.secondary)
                        Text(L10n.tr("拖入透明 PNG 到此处，或点击下方「选择主图」", en: "Drag a transparent PNG here or click Choose PNG"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(height: 106)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? SemanticTokens.accent : Color.primary.opacity(0.14),
                        style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: [5, 4])
                    )
            )
            .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }

            Button {
                previewDarkBackdrop.toggle()
            } label: {
                Image(systemName: previewDarkBackdrop ? "moon.fill" : "sun.max.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(previewDarkBackdrop ? .white.opacity(0.85) : .black.opacity(0.75))
                    .padding(6)
                    .background(Circle().fill(.ultraThinMaterial))
            }
            .buttonStyle(.plain)
            .padding(6)
            .help(L10n.tr("切换深/浅背景检查透明边缘", en: "Toggle dark/light backdrop"))
        }
    }

    var footerBar: some View {
        HStack {
            Spacer()
            Button(L10n.tr("取消", en: "Cancel")) {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Button(L10n.tr("创建并启用", en: "Create & Enable")) {
                submitQuickImport()
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canSubmit)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    func assignBodyImage(_ url: URL) {
        bodyImageURL = url
        previewImage = NSImage(contentsOf: url)
        errorMessage = nil
        if displayNameZh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let base = url.deletingPathExtension().lastPathComponent
            displayNameZh = base
            if !didManuallyEditSkinId {
                skinIdText = CornerPetCustomSkinLoader.slugifySkinId(from: base, existingIds: existingSkinIds)
            }
        }
    }

    func pickImageFile(onPicked: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .webP, .tiff, .jpeg]
        if panel.runModal() == .OK, let url = panel.url {
            onPicked(url)
        }
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else {
                url = item as? URL
            }
            guard let resolvedURL = url else { return }
            Task { @MainActor in
                assignBodyImage(resolvedURL)
            }
        }
        return true
    }

    func submitQuickImport() {
        guard let bodyURL = bodyImageURL else { return }
        do {
            let request = CustomCornerPetQuickCreateRequest(
                skinId: resolvedSkinId,
                displayNameZh: displayNameZh,
                displayNameEn: displayNameEn,
                eyeStyle: eyeStyle,
                bodyImageSourceURL: bodyURL,
                sidePeekImageSourceURL: sidePeekImageURL
            )
            try coordinator.createQuickCustomSkin(request, selectingFor: targetScope)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
