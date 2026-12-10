import Foundation

/// 单个萌宠角色的完整骨骼与纹理描述（纯数据驱动，以 rig-manifest.json 为唯一真源）
public struct CornerPetRigSpec: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var displayNameZh: String
    public var displayNameEn: String
    public var symbolName: String?
    public var eyeStyle: CornerPetEyeStyle?
    public var personality: CornerPetPersonality?
    public var liveEyesEnabled: Bool?
    public var isCustomSkin: Bool = false
    public var bodyImage: String
    public var happyOverlayImage: String?
    public var sleepOverlayImage: String?
    public var baseWidthPt: Double
    public var baseHeightPt: Double
    public var pawAnchorNormalizedY: Double
    public var rightEdgeInsetPt: Double
    public var eyes: CornerPetEyesSpec
    public var pettingZone: CornerPetNormalizedRect
    public var avoidancePeekOffsetNormalizedY: Double
    public var breathingPivotNormalizedY: Double
    public var breathingAmplitude: Double
    public var multiState: CornerPetMultiStateSpec?
    public var layeredRig: CornerPetLayeredRigSpec?
    public var sidePeek: CornerPetSidePeekSpec?

    /// 解析对应的开放萌宠标识
    public var petKind: CornerPetKind? {
        CornerPetKind(rawValue: id)
    }

    /// 返回当前应用语言下的角色名称
    public var localizedDisplayName: String {
        L10n.isEnglish ? displayNameEn : displayNameZh
    }

    /// 是否使用犬科眼白+虹膜绘制（未显式配置时根据 ID 语义回退，兼容旧版 JSON）
    public var usesCanineEyeStyle: Bool {
        if let eyeStyle {
            return eyeStyle == .canine
        }
        return !id.lowercased().contains("cat")
    }

    /// 解析实际生效的角色性格（未配置时默认回退 `.cheerful`，保持既有猫狗行为不变）
    public var resolvedPersonality: CornerPetPersonality {
        personality ?? .cheerful
    }

    /// 是否启用 120Hz 程序化活眼与羽化眼睑（默认开启，自定义整图皮肤可显式设为 false 以保留原画眼睛）
    public var isLiveEyesEnabled: Bool {
        liveEyesEnabled ?? true
    }

    /// 菜单与选择器使用的 SF Symbol 图标名（未显式配置时按猫/犬默认回退）
    public var resolvedSymbolName: String {
        if let symbolName, !symbolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return symbolName
        }
        return usesCanineEyeStyle ? "dog.fill" : "cat.fill"
    }

    /// 返回当前停靠方位下实际生效的眼睛几何规格（存在专属 sidePeek 时优先使用侧边斜探眼眶参数）
    public func activeEyes(isSideEdgeDock: Bool) -> CornerPetEyesSpec {
        if isSideEdgeDock, let sideEyes = sidePeek?.eyes {
            return sideEyes
        }
        return eyes
    }

    /// 返回当前停靠方位下实际生效的摸头热区（存在专属 sidePeek 时优先使用侧边斜探抚摸热区）
    public func activePettingZone(isSideEdgeDock: Bool) -> CornerPetNormalizedRect {
        if isSideEdgeDock, let sideZone = sidePeek?.pettingZone {
            return sideZone
        }
        return pettingZone
    }

    public init(
        id: String,
        displayNameZh: String,
        displayNameEn: String,
        symbolName: String? = nil,
        eyeStyle: CornerPetEyeStyle? = nil,
        personality: CornerPetPersonality? = nil,
        liveEyesEnabled: Bool? = nil,
        isCustomSkin: Bool = false,
        bodyImage: String,
        happyOverlayImage: String? = nil,
        sleepOverlayImage: String? = nil,
        baseWidthPt: Double,
        baseHeightPt: Double,
        pawAnchorNormalizedY: Double,
        rightEdgeInsetPt: Double,
        eyes: CornerPetEyesSpec,
        pettingZone: CornerPetNormalizedRect,
        avoidancePeekOffsetNormalizedY: Double,
        breathingPivotNormalizedY: Double,
        breathingAmplitude: Double,
        multiState: CornerPetMultiStateSpec? = nil,
        layeredRig: CornerPetLayeredRigSpec? = nil,
        sidePeek: CornerPetSidePeekSpec? = nil
    ) {
        self.id = id
        self.displayNameZh = displayNameZh
        self.displayNameEn = displayNameEn
        self.symbolName = symbolName
        self.eyeStyle = eyeStyle
        self.personality = personality
        self.liveEyesEnabled = liveEyesEnabled
        self.isCustomSkin = isCustomSkin
        self.bodyImage = bodyImage
        self.happyOverlayImage = happyOverlayImage
        self.sleepOverlayImage = sleepOverlayImage
        self.baseWidthPt = baseWidthPt
        self.baseHeightPt = baseHeightPt
        self.pawAnchorNormalizedY = pawAnchorNormalizedY
        self.rightEdgeInsetPt = rightEdgeInsetPt
        self.eyes = eyes
        self.pettingZone = pettingZone
        self.avoidancePeekOffsetNormalizedY = avoidancePeekOffsetNormalizedY
        self.breathingPivotNormalizedY = breathingPivotNormalizedY
        self.breathingAmplitude = breathingAmplitude
        self.multiState = multiState
        self.layeredRig = layeredRig
        self.sidePeek = sidePeek
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case displayNameZh
        case displayNameEn
        case symbolName
        case eyeStyle
        case personality
        case liveEyesEnabled
        case bodyImage
        case happyOverlayImage
        case sleepOverlayImage
        case baseWidthPt
        case baseHeightPt
        case pawAnchorNormalizedY
        case rightEdgeInsetPt
        case eyes
        case pettingZone
        case avoidancePeekOffsetNormalizedY
        case breathingPivotNormalizedY
        case breathingAmplitude
        case multiState
        case layeredRig
        case sidePeek
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        displayNameZh = try container.decode(String.self, forKey: .displayNameZh)
        displayNameEn = try container.decode(String.self, forKey: .displayNameEn)
        symbolName = try container.decodeIfPresent(String.self, forKey: .symbolName)
        eyeStyle = try container.decodeIfPresent(CornerPetEyeStyle.self, forKey: .eyeStyle)
        personality = try container.decodeIfPresent(CornerPetPersonality.self, forKey: .personality)
        liveEyesEnabled = try container.decodeIfPresent(Bool.self, forKey: .liveEyesEnabled)
        isCustomSkin = false
        bodyImage = try container.decode(String.self, forKey: .bodyImage)
        happyOverlayImage = try container.decodeIfPresent(String.self, forKey: .happyOverlayImage)
        sleepOverlayImage = try container.decodeIfPresent(String.self, forKey: .sleepOverlayImage)
        baseWidthPt = try container.decode(Double.self, forKey: .baseWidthPt)
        baseHeightPt = try container.decode(Double.self, forKey: .baseHeightPt)
        pawAnchorNormalizedY = try container.decode(Double.self, forKey: .pawAnchorNormalizedY)
        rightEdgeInsetPt = try container.decode(Double.self, forKey: .rightEdgeInsetPt)
        eyes = try container.decode(CornerPetEyesSpec.self, forKey: .eyes)
        pettingZone = try container.decode(CornerPetNormalizedRect.self, forKey: .pettingZone)
        avoidancePeekOffsetNormalizedY = try container.decode(Double.self, forKey: .avoidancePeekOffsetNormalizedY)
        breathingPivotNormalizedY = try container.decode(Double.self, forKey: .breathingPivotNormalizedY)
        breathingAmplitude = try container.decode(Double.self, forKey: .breathingAmplitude)
        multiState = try container.decodeIfPresent(CornerPetMultiStateSpec.self, forKey: .multiState)
        layeredRig = try container.decodeIfPresent(CornerPetLayeredRigSpec.self, forKey: .layeredRig)
        sidePeek = try container.decodeIfPresent(CornerPetSidePeekSpec.self, forKey: .sidePeek)
    }
}

/// 窗口右上角萌宠 rig-manifest.json 顶层结构
public struct CornerPetRigManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var pets: [CornerPetRigSpec]

    public init(schemaVersion: Int = 3, pets: [CornerPetRigSpec]) {
        self.schemaVersion = schemaVersion
        self.pets = pets
    }

    /// 按字符 ID 查找骨骼配置，缺失时回退内建真实清单或极简占位，绝不崩溃
    public func spec(forID id: String) -> CornerPetRigSpec {
        if let matched = pets.first(where: { $0.id == id }) {
            return matched
        }
        if let diskMatched = Self.bundledFromDisk?.pets.first(where: { $0.id == id }) {
            return diskMatched
        }
        return pets.first ?? Self.minimalEmergencySpec
    }

    /// 查找指定品种标识的骨骼配置
    public func spec(for kind: CornerPetKind) -> CornerPetRigSpec {
        spec(forID: kind.rawValue)
    }
}

public extension CornerPetRigManifest {
    /// 内建单一真源清单（优先读取 Bundle/开发目录 rig-manifest.json，彻底零重复硬编码）
    static let bundled: CornerPetRigManifest = bundledFromDisk ?? CornerPetRigManifest(
        schemaVersion: 3,
        pets: [minimalEmergencySpec]
    )

    static var defaultFallback: CornerPetRigManifest { bundled }
    static var defaultGoldenCatSpec: CornerPetRigSpec { bundled.spec(forID: "golden-cat") }
    static var defaultCorgiRedScarfSpec: CornerPetRigSpec { bundled.spec(forID: "corgi-red-scarf") }
    static var defaultCorgiCaramelBowtieSpec: CornerPetRigSpec { bundled.spec(forID: "corgi-caramel-bowtie") }
    static var defaultHuskyHeterochromiaSpec: CornerPetRigSpec { bundled.spec(forID: "husky-heterochromia") }
    static var defaultSamoyedSmileSpec: CornerPetRigSpec { bundled.spec(forID: "samoyed-smile") }

    /// 极端情况缺少全部资源包时使用的唯一安全占位（防止纯离线测试或空包崩溃）
    static let minimalEmergencySpec = CornerPetRigSpec(
        id: "golden-cat",
        displayNameZh: "金渐层大猫",
        displayNameEn: "Golden Cat",
        symbolName: "cat.fill",
        eyeStyle: .feline,
        bodyImage: "golden-cat/peek-idle.png",
        baseWidthPt: 180,
        baseHeightPt: 120,
        pawAnchorNormalizedY: 0.9219,
        rightEdgeInsetPt: 28,
        eyes: CornerPetEyesSpec(
            left: CornerPetEyeSpec(centerX: 0.4349, centerY: 0.3340, radiusX: 0.0430, radiusY: 0.0508),
            right: CornerPetEyeSpec(centerX: 0.5911, centerY: 0.3340, radiusX: 0.0430, radiusY: 0.0508),
            maxOffsetRatio: 0.24,
            pupilColorHex: "#14100E",
            irisRingColorHex: "#7A6505",
            highlightColorHex: "#FFFFFF",
            eyelidColorHex: "#E8A463"
        ),
        pettingZone: CornerPetNormalizedRect(minX: 0.305, minY: 0.065, maxX: 0.705, maxY: 0.285),
        avoidancePeekOffsetNormalizedY: 0.0,
        breathingPivotNormalizedY: 0.9219,
        breathingAmplitude: 0.015
    )

    private static let bundledFromDisk: CornerPetRigManifest? = loadBundledFromDisk()

    private static func loadBundledFromDisk() -> CornerPetRigManifest? {
        let fm = FileManager.default
        var candidateDirs: [URL] = []
        if let bundleCornerPet = Bundle.main.resourceURL?.appendingPathComponent("CornerPet", isDirectory: true) {
            candidateDirs.append(bundleCornerPet)
        }
        // 编译期源码路径向上查找 Resources/CornerPet/rig-manifest.json（保证 swift test 零环境变量命中）
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        candidateDirs.append(
            sourceRoot.appendingPathComponent("Resources", isDirectory: true).appendingPathComponent("CornerPet", isDirectory: true)
        )
        var cursor = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        for _ in 0..<6 {
            candidateDirs.append(
                cursor.appendingPathComponent("Resources", isDirectory: true).appendingPathComponent("CornerPet", isDirectory: true)
            )
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }
        let decoder = JSONDecoder()
        for dir in candidateDirs {
            let url = dir.appendingPathComponent("rig-manifest.json", isDirectory: false)
            guard fm.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url),
                  let decoded = try? decoder.decode(CornerPetRigManifest.self, from: data),
                  decoded.schemaVersion >= 1,
                  !decoded.pets.isEmpty else {
                continue
            }
            return decoded
        }
        return nil
    }
}

/// 双眼追踪限制与虹膜/瞳孔/高光/眼睑配色规格
public struct CornerPetEyesSpec: Codable, Equatable, Sendable {
    public var left: CornerPetEyeSpec
    public var right: CornerPetEyeSpec
    public var maxOffsetRatio: Double
    public var pupilColorHex: String
    public var irisRingColorHex: String
    public var highlightColorHex: String
    public var eyelidColorHex: String
    /// 可选自定义巩膜基色（用于土黄大球眼等非纯白巩膜角色，未配置时回退默认白巩膜）
    public var scleraColorHex: String?
    /// 可选自定义虹膜半径相对眼眶短半轴比例（未配置时回退犬科 0.86 / 猫科 0.96）
    public var irisRadiusRatio: Double?
    /// 可选自定义瞳孔半径相对眼眶短半轴比例（未配置时回退犬科 0.50 / 猫科 0.56）
    public var pupilRadiusRatio: Double?

    public init(
        left: CornerPetEyeSpec,
        right: CornerPetEyeSpec,
        maxOffsetRatio: Double,
        pupilColorHex: String,
        irisRingColorHex: String,
        highlightColorHex: String,
        eyelidColorHex: String,
        scleraColorHex: String? = nil,
        irisRadiusRatio: Double? = nil,
        pupilRadiusRatio: Double? = nil
    ) {
        self.left = left
        self.right = right
        self.maxOffsetRatio = maxOffsetRatio
        self.pupilColorHex = pupilColorHex
        self.irisRingColorHex = irisRingColorHex
        self.highlightColorHex = highlightColorHex
        self.eyelidColorHex = eyelidColorHex
        self.scleraColorHex = scleraColorHex
        self.irisRadiusRatio = irisRadiusRatio
        self.pupilRadiusRatio = pupilRadiusRatio
    }

    private enum CodingKeys: String, CodingKey {
        case left
        case right
        case maxOffsetRatio
        case pupilColorHex
        case irisRingColorHex
        case highlightColorHex
        case eyelidColorHex
        case scleraColorHex
        case irisRadiusRatio
        case pupilRadiusRatio
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        left = try container.decode(CornerPetEyeSpec.self, forKey: .left)
        right = try container.decode(CornerPetEyeSpec.self, forKey: .right)
        maxOffsetRatio = try container.decode(Double.self, forKey: .maxOffsetRatio)
        pupilColorHex = try container.decode(String.self, forKey: .pupilColorHex)
        irisRingColorHex = try container.decode(String.self, forKey: .irisRingColorHex)
        highlightColorHex = try container.decode(String.self, forKey: .highlightColorHex)
        eyelidColorHex = try container.decode(String.self, forKey: .eyelidColorHex)
        scleraColorHex = try container.decodeIfPresent(String.self, forKey: .scleraColorHex)
        irisRadiusRatio = try container.decodeIfPresent(Double.self, forKey: .irisRadiusRatio)
        pupilRadiusRatio = try container.decodeIfPresent(Double.self, forKey: .pupilRadiusRatio)
    }
}
