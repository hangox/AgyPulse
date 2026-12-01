import Foundation

/// 宠物所属物种（向后兼容未知字符串回退 .custom，为非猫狗角色零返工预留扩展位）
public enum CustomPetSpecies: String, Codable, CaseIterable, Identifiable, Sendable {
    case cat
    case dog
    case custom

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .cat: return L10n.tr("猫系", en: "Cat")
        case .dog: return L10n.tr("犬系", en: "Dog")
        case .custom: return L10n.tr("通用角色", en: "Custom")
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self))?.lowercased() ?? "custom"
        self = CustomPetSpecies(rawValue: raw) ?? .custom
    }
}

/// 自定义宠物外观驱动形态
public enum CustomPetAppearanceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 参数化捏宠：自定义配色、耳型、尾型与花纹，自动复用 3D Emoji / 卡通 / 微像素渲染管线
    case parametric
    /// 任意 Unicode Emoji 角色（🦊 🐼 🦕 🐉 👾 等）
    case emoji
    /// 字符画微像素矩阵（8×8 ～ 32×24）
    case pixelMatrix

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .parametric: return L10n.tr("参数化捏宠", en: "Parametric")
        case .emoji: return L10n.tr("任意 Emoji", en: "Emoji")
        case .pixelMatrix: return L10n.tr("像素点阵", en: "Pixel Art")
        }
    }
}

public enum CustomPetEarStyle: String, Codable, CaseIterable, Sendable {
    case pointed
    case floppy

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "pointed"
        self = CustomPetEarStyle(rawValue: raw) ?? .pointed
    }
}

public enum CustomPetTailStyle: String, Codable, CaseIterable, Sendable {
    case longCat, fluffyCat, stubbyCorgi, curlyShiba, huskyTail, goldenTail

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "longCat"
        self = CustomPetTailStyle(rawValue: raw) ?? .longCat
    }
}

public enum CustomPetPattern: String, Codable, CaseIterable, Sendable {
    case solid, tabby, calico, mask, corgiButt

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "solid"
        self = CustomPetPattern(rawValue: raw) ?? .solid
    }
}

/// 参数化捏宠外观配置（支持最小子集填色，缺失项回退合理默认值）
public struct CustomPetParametricSpec: Codable, Equatable, Sendable {
    public var furHex: String
    public var bellyHex: String
    public var markingHex: String
    public var collarHex: String
    public var eyeHex: String
    public var earStyle: CustomPetEarStyle
    public var tailStyle: CustomPetTailStyle
    public var pattern: CustomPetPattern
    public var bodyLen: Double?
    public var bodyH: Double?
    public var legLen: Double?

    public init(
        furHex: String = "#A855F7", bellyHex: String = "#FAF5FF", markingHex: String = "#6B21A8",
        collarHex: String = "#38BDF8", eyeHex: String = "#FDE047",
        earStyle: CustomPetEarStyle = .pointed, tailStyle: CustomPetTailStyle = .longCat,
        pattern: CustomPetPattern = .tabby, bodyLen: Double? = nil, bodyH: Double? = nil, legLen: Double? = nil
    ) {
        self.furHex = furHex
        self.bellyHex = bellyHex
        self.markingHex = markingHex
        self.collarHex = collarHex
        self.eyeHex = eyeHex
        self.earStyle = earStyle
        self.tailStyle = tailStyle
        self.pattern = pattern
        self.bodyLen = bodyLen
        self.bodyH = bodyH
        self.legLen = legLen
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.furHex = try c.decodeIfPresent(String.self, forKey: .furHex) ?? "#A855F7"
        self.bellyHex = try c.decodeIfPresent(String.self, forKey: .bellyHex) ?? "#FAF5FF"
        self.markingHex = try c.decodeIfPresent(String.self, forKey: .markingHex) ?? "#6B21A8"
        self.collarHex = try c.decodeIfPresent(String.self, forKey: .collarHex) ?? "#38BDF8"
        self.eyeHex = try c.decodeIfPresent(String.self, forKey: .eyeHex) ?? "#FDE047"
        self.earStyle = try c.decodeIfPresent(CustomPetEarStyle.self, forKey: .earStyle) ?? .pointed
        self.tailStyle = try c.decodeIfPresent(CustomPetTailStyle.self, forKey: .tailStyle) ?? .longCat
        self.pattern = try c.decodeIfPresent(CustomPetPattern.self, forKey: .pattern) ?? .tabby
        self.bodyLen = try c.decodeIfPresent(Double.self, forKey: .bodyLen)
        self.bodyH = try c.decodeIfPresent(Double.self, forKey: .bodyH)
        self.legLen = try c.decodeIfPresent(Double.self, forKey: .legLen)
    }
}

/// 字符画微像素点阵配置（默认建议 24×16，容错 8×8 ～ 32×24）
public struct CustomPetPixelMatrixSpec: Codable, Equatable, Sendable {
    public var palette: [String: String]
    public var frames: [[String]]

    public init(palette: [String: String] = [:], frames: [[String]] = []) {
        self.palette = palette
        self.frames = frames
    }

    public var isValid: Bool {
        guard let firstFrame = frames.first,
              (8...24).contains(firstFrame.count),
              let cols = firstFrame.first?.count,
              (8...32).contains(cols) else {
            return false
        }
        return frames.allSatisfy { frame in
            frame.count == firstFrame.count && frame.allSatisfy { $0.count == cols }
        }
    }
}

public struct CustomPetAppearanceSpec: Codable, Equatable, Sendable {
    public var mode: CustomPetAppearanceMode
    public var emoji: String
    public var parametric: CustomPetParametricSpec
    public var pixelMatrix: CustomPetPixelMatrixSpec

    public init(
        mode: CustomPetAppearanceMode = .parametric,
        emoji: String = "🦊",
        parametric: CustomPetParametricSpec = CustomPetParametricSpec(),
        pixelMatrix: CustomPetPixelMatrixSpec = CustomPetPixelMatrixSpec()
    ) {
        self.mode = mode
        self.emoji = emoji
        self.parametric = parametric
        self.pixelMatrix = pixelMatrix
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.mode = try c.decodeIfPresent(CustomPetAppearanceMode.self, forKey: .mode) ?? .parametric
        self.emoji = try c.decodeIfPresent(String.self, forKey: .emoji) ?? "🦊"
        self.parametric = try c.decodeIfPresent(CustomPetParametricSpec.self, forKey: .parametric) ?? CustomPetParametricSpec()
        self.pixelMatrix = try c.decodeIfPresent(CustomPetPixelMatrixSpec.self, forKey: .pixelMatrix) ?? CustomPetPixelMatrixSpec()
    }
}

public enum CustomPetTreatKind: String, Codable, CaseIterable, Sendable {
    case fish, bone, emoji

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "fish"
        self = CustomPetTreatKind(rawValue: raw) ?? .emoji
    }
}

public struct CustomPetTreatSpec: Codable, Equatable, Sendable {
    public var kind: CustomPetTreatKind
    public var label: String
    public var emoji: String

    public init(kind: CustomPetTreatKind = .emoji, label: String = "小零食", emoji: String = "🐟") {
        self.kind = kind
        self.label = label
        self.emoji = emoji
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try c.decodeIfPresent(CustomPetTreatKind.self, forKey: .kind) ?? .emoji
        self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? L10n.tr("小零食", en: "Treat")
        self.emoji = try c.decodeIfPresent(String.self, forKey: .emoji) ?? "🍪"
    }
}

public struct CustomPetBehaviorSpec: Codable, Equatable, Sendable {
    public var celebrationStyle: ComposerStatusBarPetCelebrationStyle?
    public var sleepDelaySec: Double
    public var speedMultiplier: Double
    public var enableBubbles: Bool
    public var gaitProfile: ComposerStatusBarPetGaitProfile
    public var supportsTalismanFreeze: Bool

    public init(
        celebrationStyle: ComposerStatusBarPetCelebrationStyle? = nil,
        sleepDelaySec: Double = 18.0, speedMultiplier: Double = 1.0, enableBubbles: Bool = true,
        gaitProfile: ComposerStatusBarPetGaitProfile = .quadruped, supportsTalismanFreeze: Bool = false
    ) {
        self.celebrationStyle = celebrationStyle
        self.sleepDelaySec = min(120.0, max(5.0, sleepDelaySec))
        self.speedMultiplier = min(1.8, max(0.5, speedMultiplier))
        self.enableBubbles = enableBubbles
        self.gaitProfile = gaitProfile
        self.supportsTalismanFreeze = supportsTalismanFreeze
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.celebrationStyle = try c.decodeIfPresent(ComposerStatusBarPetCelebrationStyle.self, forKey: .celebrationStyle)
        let sleep = try c.decodeIfPresent(Double.self, forKey: .sleepDelaySec) ?? 18.0
        let speed = try c.decodeIfPresent(Double.self, forKey: .speedMultiplier) ?? 1.0
        self.sleepDelaySec = min(120.0, max(5.0, sleep))
        self.speedMultiplier = min(1.8, max(0.5, speed))
        self.enableBubbles = try c.decodeIfPresent(Bool.self, forKey: .enableBubbles) ?? true
        self.gaitProfile = try c.decodeIfPresent(ComposerStatusBarPetGaitProfile.self, forKey: .gaitProfile) ?? .quadruped
        self.supportsTalismanFreeze = try c.decodeIfPresent(Bool.self, forKey: .supportsTalismanFreeze) ?? false
    }
}

public enum CustomPetSpeechKey: String, CaseIterable, Sendable {
    case idle, thinking, streaming, streamingFast, tool, compacting
    case criticalContext, wakeUp, comboCheer, treat, completedLight, completedHeavy
}

public struct CustomPetSpeechSpec: Codable, Equatable, Sendable {
    public var idle: [String] = []
    public var thinking: [String] = []
    public var streaming: [String] = []
    public var streamingFast: [String] = []
    public var tool: [String] = []
    public var compacting: [String] = []
    public var criticalContext: [String] = []
    public var wakeUp: [String] = []
    public var comboCheer: [String] = []
    public var treat: [String] = []
    public var completedLight: [String] = []
    public var completedHeavy: [String] = []

    public init(
        idle: [String] = [], thinking: [String] = [], streaming: [String] = [], streamingFast: [String] = [],
        tool: [String] = [], compacting: [String] = [], criticalContext: [String] = [], wakeUp: [String] = [],
        comboCheer: [String] = [], treat: [String] = [], completedLight: [String] = [], completedHeavy: [String] = []
    ) {
        self.idle = idle; self.thinking = thinking; self.streaming = streaming; self.streamingFast = streamingFast
        self.tool = tool; self.compacting = compacting; self.criticalContext = criticalContext; self.wakeUp = wakeUp
        self.comboCheer = comboCheer; self.treat = treat
        self.completedLight = completedLight; self.completedHeavy = completedHeavy
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        idle = try c.decodeIfPresent([String].self, forKey: .idle) ?? []
        thinking = try c.decodeIfPresent([String].self, forKey: .thinking) ?? []
        streaming = try c.decodeIfPresent([String].self, forKey: .streaming) ?? []
        streamingFast = try c.decodeIfPresent([String].self, forKey: .streamingFast) ?? []
        tool = try c.decodeIfPresent([String].self, forKey: .tool) ?? []
        compacting = try c.decodeIfPresent([String].self, forKey: .compacting) ?? []
        criticalContext = try c.decodeIfPresent([String].self, forKey: .criticalContext) ?? []
        wakeUp = try c.decodeIfPresent([String].self, forKey: .wakeUp) ?? []
        comboCheer = try c.decodeIfPresent([String].self, forKey: .comboCheer) ?? []
        treat = try c.decodeIfPresent([String].self, forKey: .treat) ?? []
        completedLight = try c.decodeIfPresent([String].self, forKey: .completedLight) ?? []
        completedHeavy = try c.decodeIfPresent([String].self, forKey: .completedHeavy) ?? []
    }

    public func lines(for key: CustomPetSpeechKey) -> [String] {
        let map: [CustomPetSpeechKey: [String]] = [
            .idle: idle,
            .thinking: thinking,
            .streaming: streaming,
            .streamingFast: streamingFast,
            .tool: tool,
            .compacting: compacting,
            .criticalContext: criticalContext,
            .wakeUp: wakeUp,
            .comboCheer: comboCheer,
            .treat: treat,
            .completedLight: completedLight,
            .completedHeavy: completedHeavy
        ]
        let raw = map[key] ?? []
        return raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

/// 单个开放式自定义宠物完整协议定义（`~/.config/agypulse/pets/<pet-id>/pet.json`）
public struct CustomPetDefinition: Codable, Equatable, Identifiable, Sendable {
    public var version: Int
    public var id: String
    public var name: String
    public var shortName: String
    public var subtitle: String
    public var species: CustomPetSpecies
    public var appearance: CustomPetAppearanceSpec
    public var treat: CustomPetTreatSpec
    public var behavior: CustomPetBehaviorSpec
    public var speech: CustomPetSpeechSpec

    public var effectiveMetrics: ComposerStatusBarPetBodyMetrics {
        let base = ComposerStatusBarPetBodyMetrics.metrics(for: species == .dog ? .husky : .orangeCat)
        let len = min(28.0, max(16.0, appearance.parametric.bodyLen ?? base.bodyLen))
        let h = min(14.0, max(8.5, appearance.parametric.bodyH ?? base.bodyH))
        let leg = min(8.5, max(3.5, appearance.parametric.legLen ?? base.legLen))
        return ComposerStatusBarPetBodyMetrics(bodyLen: len, bodyH: h, legLen: leg, earSize: base.earSize)
    }

    public var effectiveTreatKind: ComposerStatusBarPetTreatKind {
        treat.kind == .bone ? .bone : .fish
    }

    public var effectiveTreatEmoji: String? {
        let trimmed = treat.emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        if treat.kind == .emoji {
            return trimmed.isEmpty ? "🍪" : trimmed
        }
        return nil
    }

    public var contentFingerprint: String {
        let data = (try? JSONEncoder().encode(self)) ?? Data()
        return "\(id)-\(data.hashValue)"
    }

    public init(
        version: Int = 1, id: String, name: String, shortName: String? = nil, subtitle: String = "",
        species: CustomPetSpecies = .cat, appearance: CustomPetAppearanceSpec = CustomPetAppearanceSpec(),
        treat: CustomPetTreatSpec = CustomPetTreatSpec(), behavior: CustomPetBehaviorSpec = CustomPetBehaviorSpec(),
        speech: CustomPetSpeechSpec = CustomPetSpeechSpec()
    ) {
        self.version = version
        self.id = id
        self.name = name
        self.shortName = (shortName?.isEmpty == false) ? (shortName ?? name) : name
        self.subtitle = subtitle
        self.species = species
        self.appearance = appearance
        self.treat = treat
        self.behavior = behavior
        self.speech = speech
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        let decodedId = try c.decode(String.self, forKey: .id).trimmingCharacters(in: .whitespacesAndNewlines)
        guard ComposerStatusBarPetPaths.isValidPetId(decodedId) else {
            throw DecodingError.dataCorruptedError(
                forKey: .id, in: c, debugDescription: "无效自定义宠物 ID：\(decodedId)"
            )
        }
        self.id = decodedId
        let decodedName = (try c.decodeIfPresent(String.self, forKey: .name))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = decodedName.isEmpty ? decodedId : decodedName
        let decodedShort = (try c.decodeIfPresent(String.self, forKey: .shortName))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.shortName = decodedShort.isEmpty ? self.name : decodedShort
        self.subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
            ?? L10n.tr("用户自定义屋顶萌宠", en: "Custom rooftop pet companion")
        self.species = try c.decodeIfPresent(CustomPetSpecies.self, forKey: .species) ?? .custom
        self.appearance = try c.decodeIfPresent(CustomPetAppearanceSpec.self, forKey: .appearance) ?? CustomPetAppearanceSpec()
        self.treat = try c.decodeIfPresent(CustomPetTreatSpec.self, forKey: .treat) ?? CustomPetTreatSpec()
        self.behavior = try c.decodeIfPresent(CustomPetBehaviorSpec.self, forKey: .behavior) ?? CustomPetBehaviorSpec()
        self.speech = try c.decodeIfPresent(CustomPetSpeechSpec.self, forKey: .speech) ?? CustomPetSpeechSpec()
    }

    public func pickSpeech(for key: CustomPetSpeechKey) -> String? {
        guard behavior.enableBubbles else { return nil }
        let options = speech.lines(for: key)
        guard !options.isEmpty else { return nil }
        return options.randomElement()
    }
}
