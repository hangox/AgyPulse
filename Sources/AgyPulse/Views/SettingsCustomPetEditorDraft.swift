import AgyPulseCore
import Foundation

/// 开放式自定义宠物编辑草稿（支持新建、克隆改造与现有宠物编辑）
struct CustomPetEditorDraft: Identifiable, Equatable {
    let draftKey = UUID()
    var id: UUID { draftKey }

    let isNew: Bool
    let originalId: String?

    var petId: String
    var name: String
    var shortName: String
    var subtitle: String
    var species: CustomPetSpecies

    var appearanceMode: CustomPetAppearanceMode
    var emoji: String
    var furHex: String
    var bellyHex: String
    var markingHex: String
    var collarHex: String
    var eyeHex: String
    var earStyle: CustomPetEarStyle
    var tailStyle: CustomPetTailStyle
    var pattern: CustomPetPattern

    var pixelPaletteText: String
    var pixelFramesText: String

    var treatKind: CustomPetTreatKind
    var treatLabel: String
    var treatEmoji: String

    var useCustomCelebration: Bool
    var celebrationStyle: ComposerStatusBarPetCelebrationStyle
    var sleepDelaySec: Double
    var speedMultiplier: Double
    var enableBubbles: Bool
    var gaitProfile: ComposerStatusBarPetGaitProfile
    var supportsTalismanFreeze: Bool

    var speechIdle: String
    var speechThinking: String
    var speechStreaming: String
    var speechTreat: String
    var speechCompletedLight: String
    var speechCompletedHeavy: String

    static let samplePixelPalette = "O=#1E1B4B\nP=#8B5CF6\nC=#22D3EE\nW=#F8FAFC"
    static let samplePixelFrames = """
    ....OO......OO....
    ...OPPO....OPPO...
    ...OPPPPPPPPPPO...
    ..OPPPWOPPPOWPPO..
    ..OPPPCOPPPOCPPO..
    ..OPPPPPPPPPPPPO..
    ...OPPPWWWWPPPO...
    ....OOPPPPPPOO....
    ...OPPPPPPPPPPO...
    ..OPPPCCCCCCPPPO..
    ..OPPPPPPPPPPPPO..
    ...OOP..OO..POO...
    """

    static func newBlank(existingIds: Set<String>) -> Self {
        let uniqueId = nextAvailableId(base: "my_cyber_cat", existingIds: existingIds)
        return Self(
            isNew: true, originalId: nil, petId: uniqueId,
            name: L10n.tr("赛博夜猫", en: "Cyber Cat"),
            shortName: L10n.tr("夜猫", en: "CyberCat"),
            subtitle: L10n.tr("星夜紫绒毛色，陪你写代码到天亮", en: "Midnight purple coding companion"),
            species: .cat, appearanceMode: .parametric, emoji: "🦊",
            furHex: "#7C3AED", bellyHex: "#F5F3FF", markingHex: "#C084FC",
            collarHex: "#22D3EE", eyeHex: "#FDE047",
            earStyle: .pointed, tailStyle: .longCat, pattern: .tabby,
            pixelPaletteText: samplePixelPalette, pixelFramesText: samplePixelFrames,
            treatKind: .emoji, treatLabel: L10n.tr("能量电池", en: "Battery"), treatEmoji: "🔋",
            useCustomCelebration: false, celebrationStyle: .tieredCeremony,
            sleepDelaySec: 18, speedMultiplier: 1.0, enableBubbles: true,
            gaitProfile: .quadruped, supportsTalismanFreeze: false,
            speechIdle: L10n.tr("夜猫待机中…", en: "Standing by…"),
            speechThinking: L10n.tr("量子推演方案中…", en: "Computing…"),
            speechStreaming: L10n.tr("灵感高速输出中！", en: "Streaming fast!"),
            speechTreat: L10n.tr("充能完毕 ⚡", en: "Recharged ⚡"),
            speechCompletedLight: L10n.tr("小活搞定 ✨", en: "Quick win ✨"),
            speechCompletedHeavy: L10n.tr("大工程上线！完美收工～", en: "Shipped it cleanly!")
        )
    }

    static func cloning(customPet pet: CustomPetDefinition, existingIds: Set<String>) -> Self {
        let copy = editing(pet)
        let clonedId = nextAvailableId(base: "\(pet.id)_copy", existingIds: existingIds)
        return Self(
            isNew: true, originalId: nil, petId: clonedId,
            name: "\(copy.name) Copy", shortName: copy.shortName, subtitle: copy.subtitle,
            species: copy.species, appearanceMode: copy.appearanceMode, emoji: copy.emoji,
            furHex: copy.furHex, bellyHex: copy.bellyHex, markingHex: copy.markingHex,
            collarHex: copy.collarHex, eyeHex: copy.eyeHex,
            earStyle: copy.earStyle, tailStyle: copy.tailStyle, pattern: copy.pattern,
            pixelPaletteText: copy.pixelPaletteText, pixelFramesText: copy.pixelFramesText,
            treatKind: copy.treatKind, treatLabel: copy.treatLabel, treatEmoji: copy.treatEmoji,
            useCustomCelebration: copy.useCustomCelebration, celebrationStyle: copy.celebrationStyle,
            sleepDelaySec: copy.sleepDelaySec, speedMultiplier: copy.speedMultiplier, enableBubbles: copy.enableBubbles,
            gaitProfile: copy.gaitProfile, supportsTalismanFreeze: copy.supportsTalismanFreeze,
            speechIdle: copy.speechIdle, speechThinking: copy.speechThinking, speechStreaming: copy.speechStreaming,
            speechTreat: copy.speechTreat, speechCompletedLight: copy.speechCompletedLight,
            speechCompletedHeavy: copy.speechCompletedHeavy
        )
    }

    static func cloning(builtInCompanion companion: ComposerStatusBarPetCompanion, existingIds: Set<String>) -> Self {
        var draft = newBlank(existingIds: existingIds)
        draft.petId = nextAvailableId(base: "\(companion.rawValue)_custom", existingIds: existingIds)
        draft.name = "\(companion.shortTitle) Plus"
        draft.shortName = companion.shortTitle
        draft.subtitle = companion.subtitle
        if companion == .westernZombie {
            applyWesternZombiePreset(&draft, treatLabel: companion.defaultTreatLabel)
        } else if companion == .chineseZombie {
            applyChineseZombiePreset(&draft, treatLabel: companion.defaultTreatLabel)
        } else if companion == .basketballChick {
            applyBasketballChickPreset(&draft, treatLabel: companion.defaultTreatLabel)
        } else if companion.isSleigh {
            applyChristmasSleighPreset(&draft, companion: companion)
        } else {
            draft.species = companion.isDog ? .dog : .cat
            draft.treatKind = companion.isDog ? .bone : .fish
            draft.gaitProfile = .quadruped
        }
        return draft
    }

    private static func applyChristmasSleighPreset(_ draft: inout Self, companion: ComposerStatusBarPetCompanion) {
        draft.species = .custom
        draft.furHex = "#DC2626"; draft.bellyHex = "#FFFFFF"; draft.markingHex = "#FACC15"
        draft.collarHex = "#F59E0B"; draft.eyeHex = "#181210"
        draft.treatKind = .emoji; draft.treatLabel = companion.defaultTreatLabel
        draft.treatEmoji = companion.defaultTreatEmoji ?? "🍪"
        draft.gaitProfile = .sleighGlide; draft.supportsTalismanFreeze = false
        let isWest = companion == .westernSantaSleigh
        draft.speechIdle = isWest ? L10n.tr("Ho Ho Ho!", en: "Ho Ho Ho!") : L10n.tr("我全都要！", en: "I want them all!")
        draft.speechStreaming = isWest
            ? L10n.tr("红鼻子导航中 ✨", en: "Red-nose radar active ✨")
            : L10n.tr("圣诞快乐，免礼！", en: "Merry Christmas, at ease!")
        draft.speechTreat = isWest
            ? L10n.tr("哇！香喷喷的姜饼人 🍪", en: "Ooh! Fresh gingerbread man 🍪")
            : L10n.tr("冰糖葫芦！加速冲过去 🍡", en: "Tanghulu ahead! Full speed! 🍡")
        draft.speechCompletedLight = isWest
            ? L10n.tr("任务完成，叮叮当！🔔", en: "Task complete, jingle bells! 🔔")
            : L10n.tr("不错不错，赏金元宝！💰", en: "Well done, gold ingots for you! 💰")
        draft.speechCompletedHeavy = isWest
            ? L10n.tr("Ho Ho Ho! 圣诞大礼满载发放 🎁", en: "Ho Ho Ho! Holiday gifts delivered 🎁")
            : L10n.tr("大功告成！元宝红包全都要！🧧", en: "Mission complete! Ingots & red packets for all! 🧧")
    }

    private static func applyWesternZombiePreset(_ draft: inout Self, treatLabel: String) {
        draft.species = .custom
        draft.furHex = "#8EC5A2"; draft.bellyHex = "#E2E8F0"; draft.markingHex = "#475569"
        draft.collarHex = "#F59E0B"; draft.eyeHex = "#1E293B"
        draft.treatKind = .emoji; draft.treatLabel = treatLabel; draft.treatEmoji = "🧠"
        draft.gaitProfile = .zombieShuffle; draft.supportsTalismanFreeze = false
        draft.speechIdle = L10n.tr("缺 Token… 再摸摸创可贴要掉了…", en: "Low tokens... bandage slipping...")
        draft.speechTreat = L10n.tr("啊呜！小脑子满血 🧠", en: "Nom! Brain boost 🧠")
        draft.speechCompletedLight = L10n.tr("歪头比耶 ✌️ 搞定！", en: "Peace ✌️ Done!")
        draft.speechCompletedHeavy = L10n.tr("扶正脑袋！大功告成 🎉", en: "Head straight! Shipped 🎉")
    }

    private static func applyChineseZombiePreset(_ draft: inout Self, treatLabel: String) {
        draft.species = .custom
        draft.furHex = "#DDE6ED"; draft.bellyHex = "#FEF08A"; draft.markingHex = "#1E2B48"
        draft.collarHex = "#EF4444"; draft.eyeHex = "#1E293B"
        draft.treatKind = .emoji; draft.treatLabel = treatLabel; draft.treatEmoji = "🍡"
        draft.gaitProfile = .jiangshiHop; draft.supportsTalismanFreeze = true
        draft.speechIdle = L10n.tr("啪！镇尸定身 1.5 秒…", en: "Pat! Sealed for 1.5s...")
        draft.speechTreat = L10n.tr("糯米真香，灵力恢复 🍡", en: "Sweet rice ball 🍡")
        draft.speechCompletedLight = L10n.tr("承让承让 🙏 小事搞定！", en: "Humbly yours 🙏 Done!")
        draft.speechCompletedHeavy = L10n.tr("啪！符纸归位，圆满收工！", en: "Talisman back! Grand finish!")
    }

    private static func applyBasketballChickPreset(_ draft: inout Self, treatLabel: String) {
        draft.species = .custom
        draft.furHex = "#EAB308"; draft.bellyHex = "#94A3B8"; draft.markingHex = "#1E293B"
        draft.collarHex = "#EA580C"; draft.eyeHex = "#1E293B"
        draft.treatKind = .emoji; draft.treatLabel = treatLabel; draft.treatEmoji = "🌽"
        draft.gaitProfile = .dribbleBounce; draft.supportsTalismanFreeze = false
        draft.speechIdle = L10n.tr("练习时长两年半，理理思路…", en: "Practicing two and a half years, thinking...")
        draft.speechStreaming = L10n.tr("快攻推进！节奏拉满 ♪", en: "Fast break! Rhythm at max ♪")
        draft.speechTreat = L10n.tr("嘎嘣脆！香酥玉米粒 🌽", en: "Crunchy sweet corn! 🌽")
        draft.speechCompletedLight = L10n.tr("漂亮，轻松上篮！🏀", en: "Swish! Easy layup! 🏀")
        draft.speechCompletedHeavy = L10n.tr("压哨绝杀！两年半就等这一刻 ✨", en: "Buzzer-beater slam! Worth the practice ✨")
    }

    static func editing(_ pet: CustomPetDefinition) -> Self {
        let p = pet.appearance.parametric
        let px = pet.appearance.pixelMatrix
        let paletteLines = px.palette.keys.sorted().map { "\($0)=\(px.palette[$0] ?? "#FFFFFF")" }.joined(separator: "\n")
        let framesText = px.frames.map { $0.joined(separator: "\n") }.joined(separator: "\n\n")
        let s = pet.speech
        return Self(
            isNew: false, originalId: pet.id, petId: pet.id,
            name: pet.name, shortName: pet.shortName, subtitle: pet.subtitle,
            species: pet.species, appearanceMode: pet.appearance.mode, emoji: pet.appearance.emoji,
            furHex: p.furHex, bellyHex: p.bellyHex, markingHex: p.markingHex,
            collarHex: p.collarHex, eyeHex: p.eyeHex,
            earStyle: p.earStyle, tailStyle: p.tailStyle, pattern: p.pattern,
            pixelPaletteText: paletteLines.isEmpty ? samplePixelPalette : paletteLines,
            pixelFramesText: framesText.isEmpty ? samplePixelFrames : framesText,
            treatKind: pet.treat.kind, treatLabel: pet.treat.label, treatEmoji: pet.treat.emoji,
            useCustomCelebration: pet.behavior.celebrationStyle != nil,
            celebrationStyle: pet.behavior.celebrationStyle ?? .tieredCeremony,
            sleepDelaySec: pet.behavior.sleepDelaySec,
            speedMultiplier: pet.behavior.speedMultiplier,
            enableBubbles: pet.behavior.enableBubbles,
            gaitProfile: pet.behavior.gaitProfile,
            supportsTalismanFreeze: pet.behavior.supportsTalismanFreeze,
            speechIdle: s.idle.joined(separator: "\n"),
            speechThinking: s.thinking.joined(separator: "\n"),
            speechStreaming: s.streaming.joined(separator: "\n"),
            speechTreat: s.treat.joined(separator: "\n"),
            speechCompletedLight: s.completedLight.joined(separator: "\n"),
            speechCompletedHeavy: s.completedHeavy.joined(separator: "\n")
        )
    }

    func idValidationError(existingIds: Set<String>) -> String? {
        let trimmed = petId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ComposerStatusBarPetPaths.isValidPetId(trimmed) else {
            return L10n.tr(
                "ID 必须以字母或数字开头，仅限字母、数字、_、-，最长 64 字符",
                en: "ID must start with alphanumeric and contain only letters, digits, '_' or '-' (max 64)"
            )
        }
        let conflict = isNew ? existingIds.contains(trimmed) : (trimmed != originalId && existingIds.contains(trimmed))
        if conflict {
            return L10n.tr("该宠物 ID 已存在，请换一个名称", en: "This pet ID already exists")
        }
        return nil
    }

    func parsedPixelSpec() -> CustomPetPixelMatrixSpec {
        var palette: [String: String] = [:]
        for line in pixelPaletteText.components(separatedBy: .newlines) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, let key = parts[0].first, !parts[1].isEmpty {
                palette[String(key)] = parts[1]
            }
        }
        let blocks = pixelFramesText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { block in
                block.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
            .filter { !$0.isEmpty }
        return CustomPetPixelMatrixSpec(palette: palette, frames: blocks)
    }
}

extension CustomPetEditorDraft {
    func toDefinition() -> CustomPetDefinition {
        let cleanId = petId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanShort = shortName.trimmingCharacters(in: .whitespacesAndNewlines)
        return CustomPetDefinition(
            version: 1, id: cleanId, name: cleanName,
            shortName: cleanShort.isEmpty ? cleanName : cleanShort,
            subtitle: subtitle.trimmingCharacters(in: .whitespacesAndNewlines),
            species: species,
            appearance: CustomPetAppearanceSpec(
                mode: appearanceMode,
                emoji: emoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "🦊" : emoji,
                parametric: CustomPetParametricSpec(
                    furHex: furHex, bellyHex: bellyHex, markingHex: markingHex,
                    collarHex: collarHex, eyeHex: eyeHex,
                    earStyle: earStyle, tailStyle: tailStyle, pattern: pattern
                ),
                pixelMatrix: parsedPixelSpec()
            ),
            treat: CustomPetTreatSpec(
                kind: treatKind,
                label: treatLabel.trimmingCharacters(in: .whitespacesAndNewlines),
                emoji: treatEmoji.trimmingCharacters(in: .whitespacesAndNewlines)
            ),
            behavior: CustomPetBehaviorSpec(
                celebrationStyle: useCustomCelebration ? celebrationStyle : nil,
                sleepDelaySec: sleepDelaySec, speedMultiplier: speedMultiplier, enableBubbles: enableBubbles,
                gaitProfile: gaitProfile, supportsTalismanFreeze: supportsTalismanFreeze
            ),
            speech: CustomPetSpeechSpec(
                idle: splitLines(speechIdle), thinking: splitLines(speechThinking),
                streaming: splitLines(speechStreaming), treat: splitLines(speechTreat),
                completedLight: splitLines(speechCompletedLight),
                completedHeavy: splitLines(speechCompletedHeavy)
            )
        )
    }

    private func splitLines(_ raw: String) -> [String] {
        raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func nextAvailableId(base: String, existingIds: Set<String>) -> String {
        let sanitized = String(base.prefix(56))
        if !existingIds.contains(sanitized) { return sanitized }
        for index in 2...99 {
            let candidate = "\(sanitized)_\(index)"
            if !existingIds.contains(candidate) { return candidate }
        }
        return "\(sanitized)_\(Int.random(in: 100...999))"
    }
}
