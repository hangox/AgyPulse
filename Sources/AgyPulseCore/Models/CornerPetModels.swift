import CoreGraphics
import Foundation

/// 萌宠眼球渲染风格（猫科虹膜全覆盖 vs 犬科眼白+虹膜）
public enum CornerPetEyeStyle: String, Codable, Equatable, Sendable {
    case feline
    case canine
}

/// 窗口右上角 2.5D 交互萌宠开放品种标识（由 rig-manifest.json 动态驱动，新增宠物无需改代码）
public struct CornerPetKind: RawRepresentable, Hashable, Codable, Identifiable, Sendable {
    public let rawValue: String

    public var id: String { rawValue }

    public init?(rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        self.rawValue = trimmed
    }

    private init(unchecked rawValue: String) {
        self.rawValue = rawValue
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = Self(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "CornerPetKind 不能为空")
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    // 保留常用静态常量，向后兼容既有调用方与测试
    public static let goldenCat = CornerPetKind(unchecked: "golden-cat")
    public static let corgiRedScarf = CornerPetKind(unchecked: "corgi-red-scarf")
    public static let corgiCaramelBowtie = CornerPetKind(unchecked: "corgi-caramel-bowtie")
    public static let huskyHeterochromia = CornerPetKind(unchecked: "husky-heterochromia")
    public static let samoyedSmile = CornerPetKind(unchecked: "samoyed-smile")

    /// 动态返回当前清单中全部可用萌宠品种
    public static var allCases: [CornerPetKind] {
        CornerPetRigManifest.bundled.pets.map { CornerPetKind(unchecked: $0.id) }
    }

    /// 是否属于犬科风格系（决定眼白/虹膜等渲染适配）
    public var isCorgiStyle: Bool {
        CornerPetRigManifest.bundled.spec(forID: rawValue).usesCanineEyeStyle
    }

    /// 面向界面的本地化名称
    public var displayTitle: String {
        CornerPetRigManifest.bundled.spec(forID: rawValue).localizedDisplayName
    }

    /// 对应的 SF Symbol 图标名
    public var symbolName: String {
        CornerPetRigManifest.bundled.spec(forID: rawValue).resolvedSymbolName
    }
}

/// 窗口右上角萌宠尺寸倍率预设
public enum CornerPetSizePreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact
    case standard
    case large

    public var id: String { rawValue }

    /// 等比缩放倍率（0.8x / 1.0x / 1.25x）
    public var scaleFactor: Double {
        switch self {
        case .compact:
            return 0.8
        case .standard:
            return 1.0
        case .large:
            return 1.25
        }
    }

    /// 短标签（用于分段控件）
    public var shortTitle: String {
        switch self {
        case .compact:
            return L10n.tr("小", en: "S")
        case .standard:
            return L10n.tr("中", en: "M")
        case .large:
            return L10n.tr("大", en: "L")
        }
    }

    /// 带倍率说明的完整标题（用于右键菜单与无障碍朗读）
    public var displayTitle: String {
        switch self {
        case .compact:
            return L10n.tr("小 (0.8x)", en: "Compact (0.8x)")
        case .standard:
            return L10n.tr("中 (1.0x)", en: "Standard (1.0x)")
        case .large:
            return L10n.tr("大 (1.25x)", en: "Large (1.25x)")
        }
    }

    /// 根据连续缩放倍率匹配最接近的尺寸预设（用于向后兼容与摘要展示）
    public static func nearest(forScale scale: Double) -> CornerPetSizePreset {
        allCases.min { lhs, rhs in
            abs(lhs.scaleFactor - scale) < abs(rhs.scaleFactor - scale)
        } ?? .standard
    }
}

/// 窗口右上角萌宠行为状态机枚举
public enum CornerPetBehaviorState: String, Codable, CaseIterable, Equatable, Sendable {
    case idle
    case tracking
    case hunting
    case petted
    case sleeping
    case peeking
    case celebrating
    case alert
}

/// 来自宿主遥测的 AI 活动简化状态（驱动萌宠思考、写代码、庆祝与警觉情绪）
public enum CornerPetAIState: String, Equatable, Sendable {
    case idle
    case thinking
    case coding
    case running
    case completed
    case alert
}

/// 2.5D 多动作状态图精灵键（对应 10 张透明 PNG 动作资产）
public enum CornerPetSpriteKey: String, Codable, CaseIterable, Equatable, Sendable, Hashable {
    case peekIdle = "peek-idle"
    case peekThinking = "peek-thinking"
    case peekCodingTap = "peek-coding-tap"
    case peekAlertEars = "peek-alert-ears"
    case peekSleep = "peek-sleep"
    case leapOut = "leap-out"
    case trotStep1 = "trot-step-1"
    case trotStep2 = "trot-step-2"
    case trotStep3 = "trot-step-3"
    case greetPeekDown = "greet-peek-down"
}

/// 完成态跃出巡游与温柔打断阶段
public enum CornerPetPatrolPhase: String, Codable, Equatable, Sendable {
    case none
    case leapOut
    case trotOut
    case greetDown
    case returnTrot
    case interruptRetract
}

/// 单张动作精灵图的路径、窗沿基准线与展示宽倍率配置
public struct CornerPetSpriteFrameSpec: Codable, Equatable, Sendable {
    public var image: String
    public var ledgeAnchorNormalizedY: Double
    public var displayWidthScale: Double

    public init(image: String, ledgeAnchorNormalizedY: Double, displayWidthScale: Double) {
        self.image = image
        self.ledgeAnchorNormalizedY = ledgeAnchorNormalizedY
        self.displayWidthScale = displayWidthScale
    }
}

/// 工作完成跃出巡游剧本时序与停靠配置
public struct CornerPetCompletedSequenceSpec: Codable, Equatable, Sendable {
    public var leapOutDurationSec: Double
    public var trotFrames: [CornerPetSpriteKey]
    public var trotCycleOrder: [Int]
    public var trotFrameDurationSec: Double
    public var trotOutDurationSec: Double
    public var greetStopNormalizedX: Double
    public var greetDwellDurationSec: Double
    public var roofPetEchoDelaySec: Double
    public var returnTrotDurationSec: Double
    public var interruptRetractDurationSec: Double

    public init(
        leapOutDurationSec: Double = 0.45,
        trotFrames: [CornerPetSpriteKey] = [.trotStep1, .trotStep2, .trotStep3],
        trotCycleOrder: [Int] = [0, 1, 2, 1],
        trotFrameDurationSec: Double = 0.135,
        trotOutDurationSec: Double = 1.35,
        greetStopNormalizedX: Double = 0.36,
        greetDwellDurationSec: Double = 2.4,
        roofPetEchoDelaySec: Double = 0.22,
        returnTrotDurationSec: Double = 0.95,
        interruptRetractDurationSec: Double = 0.38
    ) {
        self.leapOutDurationSec = leapOutDurationSec
        self.trotFrames = trotFrames
        self.trotCycleOrder = trotCycleOrder
        self.trotFrameDurationSec = trotFrameDurationSec
        self.trotOutDurationSec = trotOutDurationSec
        self.greetStopNormalizedX = greetStopNormalizedX
        self.greetDwellDurationSec = greetDwellDurationSec
        self.roofPetEchoDelaySec = roofPetEchoDelaySec
        self.returnTrotDurationSec = returnTrotDurationSec
        self.interruptRetractDurationSec = interruptRetractDurationSec
    }

    /// 完整跃出巡游总时长（秒）
    public var totalDurationSec: Double {
        leapOutDurationSec + trotOutDurationSec + greetDwellDurationSec + returnTrotDurationSec
    }
}

/// 2.5D 多动作状态图扩展规格（向后兼容 v1 单图配置）
public struct CornerPetMultiStateSpec: Codable, Equatable, Sendable {
    public var envelopeWidthScale: Double
    public var bottomOverhangReserveNormalizedY: Double
    public var idleSleepAfterSec: Double
    public var frames: [CornerPetSpriteKey: CornerPetSpriteFrameSpec]
    public var completedSequence: CornerPetCompletedSequenceSpec

    public init(
        envelopeWidthScale: Double = 1.24,
        bottomOverhangReserveNormalizedY: Double = 0.15,
        idleSleepAfterSec: Double = 180.0,
        frames: [CornerPetSpriteKey: CornerPetSpriteFrameSpec],
        completedSequence: CornerPetCompletedSequenceSpec = CornerPetCompletedSequenceSpec()
    ) {
        self.envelopeWidthScale = envelopeWidthScale
        self.bottomOverhangReserveNormalizedY = bottomOverhangReserveNormalizedY
        self.idleSleepAfterSec = idleSleepAfterSec
        self.frames = frames
        self.completedSequence = completedSequence
    }

    private enum CodingKeys: String, CodingKey {
        case envelopeWidthScale
        case bottomOverhangReserveNormalizedY
        case idleSleepAfterSec
        case frames
        case completedSequence
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        envelopeWidthScale = try container.decodeIfPresent(Double.self, forKey: .envelopeWidthScale) ?? 1.24
        bottomOverhangReserveNormalizedY = try container.decodeIfPresent(
            Double.self,
            forKey: .bottomOverhangReserveNormalizedY
        ) ?? 0.15
        idleSleepAfterSec = try container.decodeIfPresent(Double.self, forKey: .idleSleepAfterSec) ?? 180.0
        let rawFrames = try container.decode([String: CornerPetSpriteFrameSpec].self, forKey: .frames)
        var mapped: [CornerPetSpriteKey: CornerPetSpriteFrameSpec] = [:]
        for (rawKey, frameSpec) in rawFrames {
            if let key = CornerPetSpriteKey(rawValue: rawKey) {
                mapped[key] = frameSpec
            }
        }
        frames = mapped
        completedSequence = try container.decodeIfPresent(
            CornerPetCompletedSequenceSpec.self,
            forKey: .completedSequence
        ) ?? CornerPetCompletedSequenceSpec()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(envelopeWidthScale, forKey: .envelopeWidthScale)
        try container.encode(bottomOverhangReserveNormalizedY, forKey: .bottomOverhangReserveNormalizedY)
        try container.encode(idleSleepAfterSec, forKey: .idleSleepAfterSec)
        let stringKeyed = Dictionary(uniqueKeysWithValues: frames.map { ($0.key.rawValue, $0.value) })
        try container.encode(stringKeyed, forKey: .frames)
        try container.encode(completedSequence, forKey: .completedSequence)
    }

    /// 查找对应精灵键配置，缺失时安全回退 `peekIdle`
    public func frameSpec(for key: CornerPetSpriteKey) -> CornerPetSpriteFrameSpec? {
        frames[key] ?? frames[.peekIdle]
    }
}

/// 归一化矩形区域（顶左上原点，取值范围 0...1，对应 rig-manifest.json）
public struct CornerPetNormalizedRect: Codable, Equatable, Sendable {
    public var minX: Double
    public var minY: Double
    public var maxX: Double
    public var maxY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    /// 判断给定顶左上归一化坐标是否位于矩形区域内部
    public func contains(normalizedPoint: CGPoint) -> Bool {
        normalizedPoint.x >= minX
            && normalizedPoint.x <= maxX
            && normalizedPoint.y >= minY
            && normalizedPoint.y <= maxY
    }
}

/// 物理外眼睑（位于底图上方）相对眼眶的外扩遮盖与偏置参数
public struct CornerPetOuterEyelidCoverSpec: Codable, Equatable, Sendable {
    public var scaleX: Double
    public var scaleY: Double
    public var offsetX: Double
    public var offsetY: Double

    public init(scaleX: Double = 1.24, scaleY: Double = 1.24, offsetX: Double = 0.0, offsetY: Double = 0.0) {
        self.scaleX = scaleX
        self.scaleY = scaleY
        self.offsetX = offsetX
        self.offsetY = offsetY
    }
}

/// 单只眼睛的归一化几何中心与椭圆半径（顶左上原点）
public struct CornerPetEyeSpec: Codable, Equatable, Sendable {
    public var centerX: Double
    public var centerY: Double
    public var radiusX: Double
    public var radiusY: Double
    public var outerCover: CornerPetOuterEyelidCoverSpec?
    /// 可选单眼独立虹膜外环色（支持鸳鸯异瞳，未配置时回退至全局 `CornerPetEyesSpec.irisRingColorHex`）
    public var irisRingColorHex: String?

    public init(
        centerX: Double,
        centerY: Double,
        radiusX: Double,
        radiusY: Double,
        outerCover: CornerPetOuterEyelidCoverSpec? = nil,
        irisRingColorHex: String? = nil
    ) {
        self.centerX = centerX
        self.centerY = centerY
        self.radiusX = radiusX
        self.radiusY = radiusY
        self.outerCover = outerCover
        self.irisRingColorHex = irisRingColorHex
    }

    private enum CodingKeys: String, CodingKey {
        case centerX, centerY, radiusX, radiusY, outerCover, irisRingColorHex
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        centerX = try container.decode(Double.self, forKey: .centerX)
        centerY = try container.decode(Double.self, forKey: .centerY)
        radiusX = try container.decode(Double.self, forKey: .radiusX)
        radiusY = try container.decode(Double.self, forKey: .radiusY)
        outerCover = try container.decodeIfPresent(CornerPetOuterEyelidCoverSpec.self, forKey: .outerCover)
        irisRingColorHex = try container.decodeIfPresent(String.self, forKey: .irisRingColorHex)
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

    public init(
        left: CornerPetEyeSpec,
        right: CornerPetEyeSpec,
        maxOffsetRatio: Double,
        pupilColorHex: String,
        irisRingColorHex: String,
        highlightColorHex: String,
        eyelidColorHex: String
    ) {
        self.left = left
        self.right = right
        self.maxOffsetRatio = maxOffsetRatio
        self.pupilColorHex = pupilColorHex
        self.irisRingColorHex = irisRingColorHex
        self.highlightColorHex = highlightColorHex
        self.eyelidColorHex = eyelidColorHex
    }
}
