import AgyPulseCore
import AppKit
import SwiftUI

extension SettingsCustomPetEditorSheet {
    var editorForm: some View {
        Form {
            identitySection
            appearanceSection
            treatAndBehaviorSection
            speechSection
        }
        .formStyle(.grouped)
    }

    private var identitySection: some View {
        Section {
            TextField(L10n.tr("宠物 ID（目录名）", en: "Pet ID"), text: $draft.petId)
                .font(.system(.body, design: .monospaced))
            if let idErr = draft.idValidationError(existingIds: existingIds) {
                Text(idErr)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            TextField(L10n.tr("完整名称", en: "Name"), text: $draft.name)
            TextField(L10n.tr("短名称（图鉴卡片）", en: "Short Name"), text: $draft.shortName)
            TextField(L10n.tr("性格介绍", en: "Subtitle"), text: $draft.subtitle)
            Picker(L10n.tr("物种模板", en: "Species"), selection: $draft.species) {
                ForEach(CustomPetSpecies.allCases) { species in
                    Text(species.displayTitle).tag(species)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            Text(L10n.tr("基本身份", en: "Identity"))
        }
    }

    private var appearanceSection: some View {
        Section {
            Picker(L10n.tr("外观模式", en: "Appearance Mode"), selection: $draft.appearanceMode) {
                ForEach(CustomPetAppearanceMode.allCases) { mode in
                    Text(mode.displayTitle).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            switch draft.appearanceMode {
            case .parametric:
                parametricControls
            case .emoji:
                emojiControls
            case .pixelMatrix:
                pixelMatrixControls
            }
        } header: {
            Text(L10n.tr("外观捏宠", en: "Appearance"))
        }
    }

    @ViewBuilder
    private var parametricControls: some View {
        HStack(spacing: 14) {
            colorChip(title: L10n.tr("主毛色", en: "Fur"), hex: $draft.furHex)
            colorChip(title: L10n.tr("腹毛", en: "Belly"), hex: $draft.bellyHex)
            colorChip(title: L10n.tr("斑纹", en: "Marking"), hex: $draft.markingHex)
            colorChip(title: L10n.tr("项圈", en: "Collar"), hex: $draft.collarHex)
            colorChip(title: L10n.tr("瞳色", en: "Eyes"), hex: $draft.eyeHex)
        }
        Picker(L10n.tr("耳型", en: "Ears"), selection: $draft.earStyle) {
            Text(L10n.tr("立耳", en: "Pointed")).tag(CustomPetEarStyle.pointed)
            Text(L10n.tr("垂耳", en: "Floppy")).tag(CustomPetEarStyle.floppy)
        }
        .pickerStyle(.segmented)

        Picker(L10n.tr("尾型", en: "Tail"), selection: $draft.tailStyle) {
            Text(L10n.tr("修长猫尾", en: "Long Cat")).tag(CustomPetTailStyle.longCat)
            Text(L10n.tr("蓬松猫尾", en: "Fluffy")).tag(CustomPetTailStyle.fluffyCat)
            Text(L10n.tr("小短尾", en: "Stubby")).tag(CustomPetTailStyle.stubbyCorgi)
            Text(L10n.tr("卷尾", en: "Curly")).tag(CustomPetTailStyle.curlyShiba)
            Text(L10n.tr("狼尾", en: "Husky")).tag(CustomPetTailStyle.huskyTail)
            Text(L10n.tr("羽状尾", en: "Golden")).tag(CustomPetTailStyle.goldenTail)
        }

        Picker(L10n.tr("花纹", en: "Pattern"), selection: $draft.pattern) {
            Text(L10n.tr("纯色", en: "Solid")).tag(CustomPetPattern.solid)
            Text(L10n.tr("虎斑", en: "Tabby")).tag(CustomPetPattern.tabby)
            Text(L10n.tr("三花", en: "Calico")).tag(CustomPetPattern.calico)
            Text(L10n.tr("面罩", en: "Mask")).tag(CustomPetPattern.mask)
            Text(L10n.tr("柯基臀", en: "Corgi")).tag(CustomPetPattern.corgiButt)
        }
    }

    @ViewBuilder
    private var emojiControls: some View {
        HStack {
            TextField(L10n.tr("角色 Emoji", en: "Character Emoji"), text: $draft.emoji)
                .frame(width: 90)
            Spacer()
            ForEach(["🦊", "🐼", "🦖", "🐉", "👾", "👻", "🧛"], id: \.self) { symbol in
                Button(symbol) {
                    draft.emoji = symbol
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var pixelMatrixControls: some View {
        HStack {
            Text(L10n.tr("色板（每行 X=#RRGGBB）", en: "Palette (X=#RRGGBB)"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button(L10n.tr("填入示例点阵", en: "Fill Sample")) {
                draft.pixelPaletteText = CustomPetEditorDraft.samplePixelPalette
                draft.pixelFramesText = CustomPetEditorDraft.samplePixelFrames
            }
            .controlSize(.mini)
        }
        TextEditor(text: $draft.pixelPaletteText)
            .font(.system(.caption, design: .monospaced))
            .frame(height: 58)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))

        Text(L10n.tr("点阵矩阵（8×8 ～ 32×24，`.` 代表透明，空行分隔多帧）", en: "Pixel frames (8x8 to 32x24, '.' is transparent)"))
            .font(.caption)
            .foregroundStyle(.secondary)
        TextEditor(text: $draft.pixelFramesText)
            .font(.system(size: 11, design: .monospaced))
            .frame(height: 115)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))

        if !draft.parsedPixelSpec().isValid {
            Text(L10n.tr("点阵尺寸无效：每帧须 8~32 列、8~24 行且每行等宽", en: "Invalid pixel matrix dimensions"))
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    private var treatAndBehaviorSection: some View {
        Section {
            Picker(L10n.tr("零食形态", en: "Treat Type"), selection: $draft.treatKind) {
                Text(L10n.tr("自定义 Emoji", en: "Emoji")).tag(CustomPetTreatKind.emoji)
                Text(L10n.tr("小鱼干", en: "Fish")).tag(CustomPetTreatKind.fish)
                Text(L10n.tr("小骨头", en: "Bone")).tag(CustomPetTreatKind.bone)
            }
            .pickerStyle(.segmented)

            HStack {
                TextField(L10n.tr("零食名称", en: "Treat Name"), text: $draft.treatLabel)
                if draft.treatKind == .emoji {
                    TextField("🔋", text: $draft.treatEmoji)
                        .frame(width: 56)
                }
            }

            Toggle(L10n.tr("覆盖全局完成庆祝风格", en: "Override Celebration Style"), isOn: $draft.useCustomCelebration)
            if draft.useCustomCelebration {
                Picker(L10n.tr("完成庆祝动作", en: "Celebration Style"), selection: $draft.celebrationStyle) {
                    ForEach(ComposerStatusBarPetCelebrationStyle.allCases) { style in
                        Text(style.shortTitle).tag(style)
                    }
                }
            }

            Picker(L10n.tr("物理步态模式", en: "Gait Profile"), selection: $draft.gaitProfile) {
                ForEach(ComposerStatusBarPetGaitProfile.allCases) { gait in
                    Text(gait.displayTitle).tag(gait)
                }
            }
            .pickerStyle(.segmented)

            Toggle(L10n.tr("点击额头贴符定身 1.5s", en: "Tap Talisman Freeze (1.5s)"), isOn: $draft.supportsTalismanFreeze)

            HStack {
                Text(L10n.tr("打盹延迟：\(Int(draft.sleepDelaySec)) 秒", en: "Sleep Delay: \(Int(draft.sleepDelaySec))s"))
                Slider(value: $draft.sleepDelaySec, in: 5...60, step: 1)
            }
            HStack {
                let rate = String(format: "%.2fx", draft.speedMultiplier)
                Text(L10n.tr("跑动倍率：\(rate)", en: "Speed: \(rate)"))
                Slider(value: $draft.speedMultiplier, in: 0.6...1.6, step: 0.05)
            }
            Toggle(L10n.tr("启用互动与状态气泡", en: "Show Speech Bubbles"), isOn: $draft.enableBubbles)
        } header: {
            Text(L10n.tr("零食与性格行为", en: "Treats & Behavior"))
        }
    }

    private var speechSection: some View {
        Section {
            speechEditor(title: L10n.tr("待机 / 摸头", en: "Idle / Pat"), text: $draft.speechIdle)
            speechEditor(title: L10n.tr("思考中", en: "Thinking"), text: $draft.speechThinking)
            speechEditor(title: L10n.tr("流式输出", en: "Streaming"), text: $draft.speechStreaming)
            speechEditor(title: L10n.tr("投喂零食", en: "Treat"), text: $draft.speechTreat)
            speechEditor(title: L10n.tr("轻度完成庆祝", en: "Light Complete"), text: $draft.speechCompletedLight)
            speechEditor(title: L10n.tr("重度完成庆祝", en: "Heavy Complete"), text: $draft.speechCompletedHeavy)
        } header: {
            Text(L10n.tr("专属台词（每行一条，随机轮播）", en: "Custom Speech Lines (one per line)"))
        }
    }

    private func speechEditor(title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: text)
                .font(.caption)
                .frame(height: 42)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.10)))
        }
    }

    private func colorChip(title: String, hex: Binding<String>) -> some View {
        VStack(spacing: 3) {
            ColorPicker("", selection: colorBinding(for: hex), supportsOpacity: false)
                .labelsHidden()
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func colorBinding(for hexBinding: Binding<String>) -> Binding<Color> {
        Binding(
            get: { Self.colorFromHex(hexBinding.wrappedValue) },
            set: { hexBinding.wrappedValue = Self.hexFromColor($0) }
        )
    }

    private static func colorFromHex(_ hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return .purple }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    private static func hexFromColor(_ color: Color) -> String {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.purple
        let r = Int((ns.redComponent * 255.0).rounded())
        let g = Int((ns.greenComponent * 255.0).rounded())
        let b = Int((ns.blueComponent * 255.0).rounded())
        return String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }
}
