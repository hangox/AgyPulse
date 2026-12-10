import Foundation

/// 窗口右上角萌宠 24fps 透明视频演出片段标识
public enum CornerPetActiveVideoClip: String, Codable, Equatable, Sendable {
    case none
    case trotLoop = "trot-loop"
    case greetWave = "greet-wave"
    case yawnToSleep = "yawn-to-sleep"
}

/// 顶左上归一化锚点坐标（0...1）
public struct CornerPetNormalizedPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// v3 方案 3 拆层微表情 + 24fps 透明动画演出扩展规格（向后兼容 v1/v2 配置）
public struct CornerPetLayeredRigSpec: Codable, Equatable, Sendable {
    public var baseHeadBodyImage: String
    public var earLeftImage: String
    public var earRightImage: String
    public var earLeftPivot: CornerPetNormalizedPoint
    public var earRightPivot: CornerPetNormalizedPoint
    public var pawLeftImage: String
    public var pawRightImage: String
    public var pawLeftPivot: CornerPetNormalizedPoint
    public var pawRightPivot: CornerPetNormalizedPoint
    public var eyeSparkleOverlayImage: String?
    public var eyeDrowsyOverlayImage: String?
    public var mouthFocusOverlayImage: String?
    public var mouthYawnOverlayImage: String?
    public var trotLoopVideo: String?
    public var greetWaveVideo: String?
    public var yawnToSleepVideo: String?
    public var videoCanvasScaleMultiplier: Double
    /// 右爪是否附着于头部图层组（如吸手手右臂绕嘴角微摆，脱离前景窗沿下移与投影）
    public var pawRightAttachedToHead: Bool?

    public var isPawRightAttachedToHead: Bool {
        pawRightAttachedToHead ?? false
    }

    public init(
        baseHeadBodyImage: String,
        earLeftImage: String,
        earRightImage: String,
        earLeftPivot: CornerPetNormalizedPoint,
        earRightPivot: CornerPetNormalizedPoint,
        pawLeftImage: String,
        pawRightImage: String,
        pawLeftPivot: CornerPetNormalizedPoint,
        pawRightPivot: CornerPetNormalizedPoint,
        eyeSparkleOverlayImage: String? = nil,
        eyeDrowsyOverlayImage: String? = nil,
        mouthFocusOverlayImage: String? = nil,
        mouthYawnOverlayImage: String? = nil,
        trotLoopVideo: String? = nil,
        greetWaveVideo: String? = nil,
        yawnToSleepVideo: String? = nil,
        videoCanvasScaleMultiplier: Double = 1.25,
        pawRightAttachedToHead: Bool? = nil
    ) {
        self.baseHeadBodyImage = baseHeadBodyImage
        self.earLeftImage = earLeftImage
        self.earRightImage = earRightImage
        self.earLeftPivot = earLeftPivot
        self.earRightPivot = earRightPivot
        self.pawLeftImage = pawLeftImage
        self.pawRightImage = pawRightImage
        self.pawLeftPivot = pawLeftPivot
        self.pawRightPivot = pawRightPivot
        self.eyeSparkleOverlayImage = eyeSparkleOverlayImage
        self.eyeDrowsyOverlayImage = eyeDrowsyOverlayImage
        self.mouthFocusOverlayImage = mouthFocusOverlayImage
        self.mouthYawnOverlayImage = mouthYawnOverlayImage
        self.trotLoopVideo = trotLoopVideo
        self.greetWaveVideo = greetWaveVideo
        self.yawnToSleepVideo = yawnToSleepVideo
        self.videoCanvasScaleMultiplier = videoCanvasScaleMultiplier
        self.pawRightAttachedToHead = pawRightAttachedToHead
    }

    private enum CodingKeys: String, CodingKey {
        case baseHeadBodyImage
        case earLeftImage
        case earRightImage
        case earLeftPivot
        case earRightPivot
        case pawLeftImage
        case pawRightImage
        case pawLeftPivot
        case pawRightPivot
        case eyeSparkleOverlayImage
        case eyeDrowsyOverlayImage
        case mouthFocusOverlayImage
        case mouthYawnOverlayImage
        case trotLoopVideo
        case greetWaveVideo
        case yawnToSleepVideo
        case videoCanvasScaleMultiplier
        case pawRightAttachedToHead
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baseHeadBodyImage = try c.decode(String.self, forKey: .baseHeadBodyImage)
        earLeftImage = try c.decode(String.self, forKey: .earLeftImage)
        earRightImage = try c.decode(String.self, forKey: .earRightImage)
        earLeftPivot = try c.decode(CornerPetNormalizedPoint.self, forKey: .earLeftPivot)
        earRightPivot = try c.decode(CornerPetNormalizedPoint.self, forKey: .earRightPivot)
        pawLeftImage = try c.decode(String.self, forKey: .pawLeftImage)
        pawRightImage = try c.decode(String.self, forKey: .pawRightImage)
        pawLeftPivot = try c.decode(CornerPetNormalizedPoint.self, forKey: .pawLeftPivot)
        pawRightPivot = try c.decode(CornerPetNormalizedPoint.self, forKey: .pawRightPivot)
        eyeSparkleOverlayImage = try c.decodeIfPresent(String.self, forKey: .eyeSparkleOverlayImage)
        eyeDrowsyOverlayImage = try c.decodeIfPresent(String.self, forKey: .eyeDrowsyOverlayImage)
        mouthFocusOverlayImage = try c.decodeIfPresent(String.self, forKey: .mouthFocusOverlayImage)
        mouthYawnOverlayImage = try c.decodeIfPresent(String.self, forKey: .mouthYawnOverlayImage)
        trotLoopVideo = try c.decodeIfPresent(String.self, forKey: .trotLoopVideo)
        greetWaveVideo = try c.decodeIfPresent(String.self, forKey: .greetWaveVideo)
        yawnToSleepVideo = try c.decodeIfPresent(String.self, forKey: .yawnToSleepVideo)
        videoCanvasScaleMultiplier = try c.decodeIfPresent(Double.self, forKey: .videoCanvasScaleMultiplier) ?? 1.25
        pawRightAttachedToHead = try c.decodeIfPresent(Bool.self, forKey: .pawRightAttachedToHead)
    }
}

/// 边缘探头黄金比例几何与物理标定参数（顶沿半头压爪 + 侧边 2/3 头探出唯一真源）
public struct CornerPetEdgeCalibration: Codable, Equatable, Sendable {
    public var topExposedHeadRatio: Double
    public var topEngagedExtraRatio: Double
    public var topPettedExtraRatio: Double
    public var topForegroundPawDropPt: Double
    public var topForegroundPawSpreadPt: Double
    public var topShySinkRatio: Double
    public var sideExposedHeadRatio: Double
    public var sideEngagedExtraRatio: Double
    public var sidePettedExtraRatio: Double
    public var sideScaleMultiplier: Double
    public var sideDefaultNormalizedY: Double
    public var sideTiltOffsetRadians: Double
    public var sideShyHideRatio: Double

    /// 网页可视化工作台标定的默认黄金比例参数
    public static let goldenDefault = CornerPetEdgeCalibration(
        topExposedHeadRatio: 0.56,
        topEngagedExtraRatio: 0.05,
        topPettedExtraRatio: 0.08,
        topForegroundPawDropPt: 14.0,
        topForegroundPawSpreadPt: 4.0,
        topShySinkRatio: 0.58,
        sideExposedHeadRatio: 0.66,
        sideEngagedExtraRatio: 0.08,
        sidePettedExtraRatio: 0.14,
        sideScaleMultiplier: 0.95,
        sideDefaultNormalizedY: 0.38,
        sideTiltOffsetRadians: 0.0,
        sideShyHideRatio: 0.68
    )

    public init(
        topExposedHeadRatio: Double = 0.56,
        topEngagedExtraRatio: Double = 0.05,
        topPettedExtraRatio: Double = 0.08,
        topForegroundPawDropPt: Double = 14.0,
        topForegroundPawSpreadPt: Double = 4.0,
        topShySinkRatio: Double = 0.58,
        sideExposedHeadRatio: Double = 0.66,
        sideEngagedExtraRatio: Double = 0.08,
        sidePettedExtraRatio: Double = 0.14,
        sideScaleMultiplier: Double = 0.95,
        sideDefaultNormalizedY: Double = 0.38,
        sideTiltOffsetRadians: Double = 0.0,
        sideShyHideRatio: Double = 0.68
    ) {
        self.topExposedHeadRatio = topExposedHeadRatio
        self.topEngagedExtraRatio = topEngagedExtraRatio
        self.topPettedExtraRatio = topPettedExtraRatio
        self.topForegroundPawDropPt = topForegroundPawDropPt
        self.topForegroundPawSpreadPt = topForegroundPawSpreadPt
        self.topShySinkRatio = topShySinkRatio
        self.sideExposedHeadRatio = sideExposedHeadRatio
        self.sideEngagedExtraRatio = sideEngagedExtraRatio
        self.sidePettedExtraRatio = sidePettedExtraRatio
        self.sideScaleMultiplier = sideScaleMultiplier
        self.sideDefaultNormalizedY = sideDefaultNormalizedY
        self.sideTiltOffsetRadians = sideTiltOffsetRadians
        self.sideShyHideRatio = sideShyHideRatio
    }
}

/// 窗口左右侧边「从墙后正立探出」专属贴图与墙沿门框规格（向后兼容旧版无此字段配置）
public struct CornerPetSidePeekSpec: Codable, Equatable, Sendable {
    public var image: String
    public var baseHeadBodyImage: String?
    public var pawUpperImage: String?
    public var pawLowerImage: String?
    public var pawUpperPivot: CornerPetNormalizedPoint?
    public var pawLowerPivot: CornerPetNormalizedPoint?
    public var baseWidthPt: Double
    public var baseHeightPt: Double
    public var wallAnchorNormalizedX: Double
    public var contentStartNormalizedX: Double
    public var pawOverhangMaxNormalizedX: Double
    public var eyes: CornerPetEyesSpec
    public var liveEyesEnabled: Bool?
    public var headBaseTiltRadians: Double
    public var pettingZone: CornerPetNormalizedRect
    /// 上侧斜爪是否为嘴边动作臂（如吸手手微摆，禁用大幅扶框拍打位移）
    public var pawUpperMouthAction: Bool?

    /// 侧边专属图是否启用 120Hz 活眼与眼睑（未挖眼单图默认关闭，保留原画眼睛）
    public var isLiveEyesEnabled: Bool {
        liveEyesEnabled ?? true
    }

    /// 上侧斜爪是否绕嘴边枢纽做轻柔吮指微摆
    public var isPawUpperMouthAction: Bool {
        pawUpperMouthAction ?? false
    }

    public init(
        image: String,
        baseHeadBodyImage: String? = nil,
        pawUpperImage: String? = nil,
        pawLowerImage: String? = nil,
        pawUpperPivot: CornerPetNormalizedPoint? = nil,
        pawLowerPivot: CornerPetNormalizedPoint? = nil,
        baseWidthPt: Double = 168.0,
        baseHeightPt: Double = 168.0,
        wallAnchorNormalizedX: Double = 0.8428,
        contentStartNormalizedX: Double = 0.152,
        pawOverhangMaxNormalizedX: Double = 0.914,
        eyes: CornerPetEyesSpec,
        liveEyesEnabled: Bool? = nil,
        headBaseTiltRadians: Double = -0.50,
        pettingZone: CornerPetNormalizedRect,
        pawUpperMouthAction: Bool? = nil
    ) {
        self.image = image
        self.baseHeadBodyImage = baseHeadBodyImage
        self.pawUpperImage = pawUpperImage
        self.pawLowerImage = pawLowerImage
        self.pawUpperPivot = pawUpperPivot
        self.pawLowerPivot = pawLowerPivot
        self.baseWidthPt = baseWidthPt
        self.baseHeightPt = baseHeightPt
        self.wallAnchorNormalizedX = wallAnchorNormalizedX
        self.contentStartNormalizedX = contentStartNormalizedX
        self.pawOverhangMaxNormalizedX = pawOverhangMaxNormalizedX
        self.eyes = eyes
        self.liveEyesEnabled = liveEyesEnabled
        self.headBaseTiltRadians = headBaseTiltRadians
        self.pettingZone = pettingZone
        self.pawUpperMouthAction = pawUpperMouthAction
    }

    private enum CodingKeys: String, CodingKey {
        case image
        case baseHeadBodyImage
        case pawUpperImage
        case pawLowerImage
        case pawUpperPivot
        case pawLowerPivot
        case baseWidthPt
        case baseHeightPt
        case wallAnchorNormalizedX
        case contentStartNormalizedX
        case pawOverhangMaxNormalizedX
        case eyes
        case liveEyesEnabled
        case headBaseTiltRadians
        case pettingZone
        case pawUpperMouthAction
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        image = try c.decode(String.self, forKey: .image)
        baseHeadBodyImage = try c.decodeIfPresent(String.self, forKey: .baseHeadBodyImage)
        pawUpperImage = try c.decodeIfPresent(String.self, forKey: .pawUpperImage)
        pawLowerImage = try c.decodeIfPresent(String.self, forKey: .pawLowerImage)
        pawUpperPivot = try c.decodeIfPresent(CornerPetNormalizedPoint.self, forKey: .pawUpperPivot)
        pawLowerPivot = try c.decodeIfPresent(CornerPetNormalizedPoint.self, forKey: .pawLowerPivot)
        baseWidthPt = try c.decodeIfPresent(Double.self, forKey: .baseWidthPt) ?? 168.0
        baseHeightPt = try c.decodeIfPresent(Double.self, forKey: .baseHeightPt) ?? 168.0
        wallAnchorNormalizedX = try c.decodeIfPresent(Double.self, forKey: .wallAnchorNormalizedX) ?? 0.8428
        contentStartNormalizedX = try c.decodeIfPresent(Double.self, forKey: .contentStartNormalizedX) ?? 0.152
        pawOverhangMaxNormalizedX = try c.decodeIfPresent(Double.self, forKey: .pawOverhangMaxNormalizedX) ?? 0.914
        let decodedEyes = try c.decodeIfPresent(CornerPetEyesSpec.self, forKey: .eyes)
        let decodedLiveEyes = try c.decodeIfPresent(Bool.self, forKey: .liveEyesEnabled)
        eyes = decodedEyes ?? Self.fallbackSideEyesSpec
        liveEyesEnabled = decodedLiveEyes ?? (decodedEyes == nil ? false : nil)
        headBaseTiltRadians = try c.decodeIfPresent(Double.self, forKey: .headBaseTiltRadians) ?? -0.50
        pettingZone = try c.decodeIfPresent(CornerPetNormalizedRect.self, forKey: .pettingZone)
            ?? CornerPetNormalizedRect(minX: 0.25, minY: 0.12, maxX: 0.85, maxY: 0.56)
        pawUpperMouthAction = try c.decodeIfPresent(Bool.self, forKey: .pawUpperMouthAction)
    }

    /// 侧探图未显式标定眼眶坐标时的安全占位规格（此时默认关闭程序化活眼）
    public static let fallbackSideEyesSpec = CornerPetEyesSpec(
        left: CornerPetEyeSpec(centerX: 0.62, centerY: 0.45, radiusX: 0.032, radiusY: 0.032),
        right: CornerPetEyeSpec(centerX: 0.74, centerY: 0.39, radiusX: 0.032, radiusY: 0.032),
        maxOffsetRatio: 0.22,
        pupilColorHex: "#14100E",
        irisRingColorHex: "#5A3214",
        highlightColorHex: "#FFFFFF",
        eyelidColorHex: "#E8C39E"
    )
}
