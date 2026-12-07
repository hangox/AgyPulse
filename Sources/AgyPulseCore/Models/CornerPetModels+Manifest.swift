import Foundation

/// 单个萌宠角色的完整骨骼与纹理描述（兼容 rig-manifest.json v1 与 v2 多动作规范）
public struct CornerPetRigSpec: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var displayNameZh: String
    public var displayNameEn: String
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

    /// 解析对应的内置萌宠品种（若为外部扩展 ID 返回 nil）
    public var petKind: CornerPetKind? {
        CornerPetKind(rawValue: id)
    }

    /// 返回当前应用语言下的角色名称
    public var localizedDisplayName: String {
        L10n.isEnglish ? displayNameEn : displayNameZh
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

    public init(schemaVersion: Int = 2, pets: [CornerPetRigSpec]) {
        self.schemaVersion = schemaVersion
        self.pets = pets
    }

    /// 查找指定品种的骨骼配置，缺失时自动回退内建默认值
    public func spec(for kind: CornerPetKind) -> CornerPetRigSpec {
        pets.first { $0.id == kind.rawValue }
            ?? Self.defaultFallback.pets.first { $0.id == kind.rawValue }
            ?? Self.defaultGoldenCatSpec
    }
}

public extension CornerPetRigManifest {
    /// 内建「金渐层大猫」v2 多动作规格（与 rig-manifest.json 实测标定严格一致）
    static let defaultGoldenCatMultiState = CornerPetMultiStateSpec(
        envelopeWidthScale: 1.24,
        bottomOverhangReserveNormalizedY: 0.15,
        idleSleepAfterSec: 180.0,
        frames: [
            .peekIdle: CornerPetSpriteFrameSpec(
                image: "golden-cat/peek-idle.png",
                ledgeAnchorNormalizedY: 0.9219,
                displayWidthScale: 1.0
            ),
            .peekThinking: CornerPetSpriteFrameSpec(
                image: "golden-cat/peek-thinking.png",
                ledgeAnchorNormalizedY: 0.9219,
                displayWidthScale: 1.0
            ),
            .peekCodingTap: CornerPetSpriteFrameSpec(
                image: "golden-cat/peek-coding-tap.png",
                ledgeAnchorNormalizedY: 0.9219,
                displayWidthScale: 1.0
            ),
            .peekAlertEars: CornerPetSpriteFrameSpec(
                image: "golden-cat/peek-alert-ears.png",
                ledgeAnchorNormalizedY: 0.9219,
                displayWidthScale: 1.0
            ),
            .peekSleep: CornerPetSpriteFrameSpec(
                image: "golden-cat/peek-sleep.png",
                ledgeAnchorNormalizedY: 0.9219,
                displayWidthScale: 1.0
            ),
            .leapOut: CornerPetSpriteFrameSpec(
                image: "golden-cat/leap-out.png",
                ledgeAnchorNormalizedY: 0.9219,
                displayWidthScale: 1.09
            ),
            .trotStep1: CornerPetSpriteFrameSpec(
                image: "golden-cat/trot-step-1.png",
                ledgeAnchorNormalizedY: 0.9219,
                displayWidthScale: 1.24
            ),
            .trotStep2: CornerPetSpriteFrameSpec(
                image: "golden-cat/trot-step-2.png",
                ledgeAnchorNormalizedY: 0.9219,
                displayWidthScale: 1.24
            ),
            .trotStep3: CornerPetSpriteFrameSpec(
                image: "golden-cat/trot-step-3.png",
                ledgeAnchorNormalizedY: 0.9219,
                displayWidthScale: 1.24
            ),
            .greetPeekDown: CornerPetSpriteFrameSpec(
                image: "golden-cat/greet-peek-down.png",
                ledgeAnchorNormalizedY: 0.8047,
                displayWidthScale: 1.18
            ),
        ],
        completedSequence: CornerPetCompletedSequenceSpec(
            leapOutDurationSec: 0.26,
            greetDwellDurationSec: 2.8
        )
    )

    /// 内建「金渐层大猫」v3 方案 3 拆层微表情与 24fps 透明动画规格
    static let defaultGoldenCatLayeredRig = CornerPetLayeredRigSpec(
        baseHeadBodyImage: "golden-cat/rig-layers/base-head-body.png",
        earLeftImage: "golden-cat/rig-layers/ear-left.png",
        earRightImage: "golden-cat/rig-layers/ear-right.png",
        earLeftPivot: CornerPetNormalizedPoint(x: 0.3802, y: 0.2305),
        earRightPivot: CornerPetNormalizedPoint(x: 0.6458, y: 0.2305),
        pawLeftImage: "golden-cat/rig-layers/paw-left.png",
        pawRightImage: "golden-cat/rig-layers/paw-right.png",
        pawLeftPivot: CornerPetNormalizedPoint(x: 0.3724, y: 0.8594),
        pawRightPivot: CornerPetNormalizedPoint(x: 0.6432, y: 0.8594),
        eyeSparkleOverlayImage: nil,
        eyeDrowsyOverlayImage: nil,
        mouthFocusOverlayImage: nil,
        mouthYawnOverlayImage: nil,
        trotLoopVideo: "golden-cat/alpha-clips/trot-loop.mov",
        greetWaveVideo: "golden-cat/alpha-clips/greet-wave.mov",
        yawnToSleepVideo: "golden-cat/alpha-clips/yawn-to-sleep.mov",
        videoCanvasScaleMultiplier: 1.25
    )

    /// 内建「金渐层大猫」默认规格（与 rig-manifest.json 实测标定严格一致）
    static let defaultGoldenCatSpec = CornerPetRigSpec(
        id: CornerPetKind.goldenCat.rawValue,
        displayNameZh: "金渐层大猫",
        displayNameEn: "Golden Cat",
        bodyImage: "golden-cat/peek-idle.png",
        happyOverlayImage: nil,
        sleepOverlayImage: nil,
        baseWidthPt: 180,
        baseHeightPt: 120,
        pawAnchorNormalizedY: 0.9219,
        rightEdgeInsetPt: 28,
        eyes: CornerPetEyesSpec(
            left: CornerPetEyeSpec(
                centerX: 0.4349,
                centerY: 0.3340,
                radiusX: 0.0430,
                radiusY: 0.0508,
                outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.62, scaleY: 1.78, offsetX: 0.0, offsetY: 0.004)
            ),
            right: CornerPetEyeSpec(
                centerX: 0.5911,
                centerY: 0.3340,
                radiusX: 0.0430,
                radiusY: 0.0508,
                outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.82, scaleY: 1.98, offsetX: -0.0045, offsetY: 0.0135)
            ),
            maxOffsetRatio: 0.24,
            pupilColorHex: "#14100E",
            irisRingColorHex: "#7A6505",
            highlightColorHex: "#FFFFFF",
            eyelidColorHex: "#E8A463"
        ),
        pettingZone: CornerPetNormalizedRect(minX: 0.305, minY: 0.065, maxX: 0.705, maxY: 0.285),
        avoidancePeekOffsetNormalizedY: 0.0,
        breathingPivotNormalizedY: 0.9219,
        breathingAmplitude: 0.015,
        multiState: defaultGoldenCatMultiState,
        layeredRig: defaultGoldenCatLayeredRig,
        sidePeek: defaultGoldenCatSidePeek
    )

    /// 内建「胖柯基萌犬」默认规格（与 rig-manifest.json 实测标定严格一致）
    static let defaultCorgiDogSpec = CornerPetRigSpec(
        id: CornerPetKind.corgiDog.rawValue,
        displayNameZh: "胖柯基萌犬",
        displayNameEn: "Pembroke Corgi",
        bodyImage: "corgi-dog/body.png",
        happyOverlayImage: nil,
        sleepOverlayImage: nil,
        baseWidthPt: 168,
        baseHeightPt: 165.08,
        pawAnchorNormalizedY: 0.9697,
        rightEdgeInsetPt: 28,
        eyes: CornerPetEyesSpec(
            left: CornerPetEyeSpec(
                centerX: 0.317,
                centerY: 0.405,
                radiusX: 0.079,
                radiusY: 0.068,
                outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.28, scaleY: 1.32, offsetX: 0.0, offsetY: 0.002)
            ),
            right: CornerPetEyeSpec(
                centerX: 0.486,
                centerY: 0.401,
                radiusX: 0.075,
                radiusY: 0.071,
                outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.28, scaleY: 1.32, offsetX: 0.0, offsetY: 0.002)
            ),
            maxOffsetRatio: 0.34,
            pupilColorHex: "#14100E",
            irisRingColorHex: "#412008",
            highlightColorHex: "#FFFFFF",
            eyelidColorHex: "#DF9A5D"
        ),
        pettingZone: CornerPetNormalizedRect(minX: 0.1608, minY: 0.1273, maxX: 0.6503, maxY: 0.3277),
        avoidancePeekOffsetNormalizedY: 0.56,
        breathingPivotNormalizedY: 0.9,
        breathingAmplitude: 0.018,
        multiState: nil
    )

    /// 内建默认清单（确保打包资产尚未放入时安全运行与测试）
    static let defaultFallback = CornerPetRigManifest(
        schemaVersion: 3,
        pets: [
            defaultGoldenCatSpec,
            defaultCorgiDogSpec,
            defaultCorgiRedScarfSpec,
            defaultCorgiTricolorGeekSpec,
            defaultCorgiCaramelBowtieSpec,
        ]
    )
}
