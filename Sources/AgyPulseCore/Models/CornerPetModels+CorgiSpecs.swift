import Foundation

private struct LayeredCorgiSpecSeed {
    let kind: CornerPetKind
    let displayNameZh: String
    let displayNameEn: String
    let pawAnchorNormalizedY: Double
    let eyes: CornerPetEyesSpec
    let pettingZone: CornerPetNormalizedRect
    let earLeftPivot: CornerPetNormalizedPoint
    let earRightPivot: CornerPetNormalizedPoint
    let pawLeftPivot: CornerPetNormalizedPoint
    let pawRightPivot: CornerPetNormalizedPoint
    let sidePeek: CornerPetSidePeekSpec?
}

public extension CornerPetRigManifest {
    private static func makeLayeredCorgiMultiState(
        folder: String,
        pawAnchorNormalizedY: Double
    ) -> CornerPetMultiStateSpec {
        let idleFrame = CornerPetSpriteFrameSpec(
            image: "\(folder)/body.png",
            ledgeAnchorNormalizedY: pawAnchorNormalizedY,
            displayWidthScale: 1.0
        )
        var frames: [CornerPetSpriteKey: CornerPetSpriteFrameSpec] = [:]
        for key in CornerPetSpriteKey.allCases {
            frames[key] = idleFrame
        }
        return CornerPetMultiStateSpec(
            envelopeWidthScale: 1.24,
            bottomOverhangReserveNormalizedY: 0.15,
            idleSleepAfterSec: 180.0,
            frames: frames,
            completedSequence: CornerPetCompletedSequenceSpec(
                leapOutDurationSec: 0.24,
                greetDwellDurationSec: 2.8
            )
        )
    }

    private static func makeLayeredCorgiSpec(_ seed: LayeredCorgiSpecSeed) -> CornerPetRigSpec {
        let folder = seed.kind.rawValue
        let layered = CornerPetLayeredRigSpec(
            baseHeadBodyImage: "\(folder)/rig-layers/base-head-body.png",
            earLeftImage: "\(folder)/rig-layers/ear-left.png",
            earRightImage: "\(folder)/rig-layers/ear-right.png",
            earLeftPivot: seed.earLeftPivot,
            earRightPivot: seed.earRightPivot,
            pawLeftImage: "\(folder)/rig-layers/paw-left.png",
            pawRightImage: "\(folder)/rig-layers/paw-right.png",
            pawLeftPivot: seed.pawLeftPivot,
            pawRightPivot: seed.pawRightPivot,
            eyeSparkleOverlayImage: nil,
            eyeDrowsyOverlayImage: nil,
            mouthFocusOverlayImage: nil,
            mouthYawnOverlayImage: nil,
            trotLoopVideo: "\(folder)/alpha-clips/trot-loop.mov",
            greetWaveVideo: "\(folder)/alpha-clips/greet-wave.mov",
            yawnToSleepVideo: "\(folder)/alpha-clips/yawn-to-sleep.mov",
            videoCanvasScaleMultiplier: 1.25
        )
        return CornerPetRigSpec(
            id: folder,
            displayNameZh: seed.displayNameZh,
            displayNameEn: seed.displayNameEn,
            bodyImage: "\(folder)/body.png",
            happyOverlayImage: nil,
            sleepOverlayImage: nil,
            baseWidthPt: 180,
            baseHeightPt: 120,
            pawAnchorNormalizedY: seed.pawAnchorNormalizedY,
            rightEdgeInsetPt: 28,
            eyes: seed.eyes,
            pettingZone: seed.pettingZone,
            avoidancePeekOffsetNormalizedY: 0.0,
            breathingPivotNormalizedY: seed.pawAnchorNormalizedY,
            breathingAmplitude: 0.015,
            multiState: makeLayeredCorgiMultiState(folder: folder, pawAnchorNormalizedY: seed.pawAnchorNormalizedY),
            layeredRig: layered,
            sidePeek: seed.sidePeek
        )
    }

    /// 内建「红围巾柯基」v3 方案 3 + 侧边双爪扶门框探头规格
    static let defaultCorgiRedScarfSpec = makeLayeredCorgiSpec(LayeredCorgiSpecSeed(
        kind: .corgiRedScarf,
        displayNameZh: "红围巾柯基",
        displayNameEn: "Red Scarf Corgi",
        pawAnchorNormalizedY: 0.892,
        eyes: CornerPetEyesSpec(
            left: CornerPetEyeSpec(
                centerX: 0.431,
                centerY: 0.415,
                radiusX: 0.043,
                radiusY: 0.056,
                outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.24, scaleY: 1.24)
            ),
            right: CornerPetEyeSpec(
                centerX: 0.573,
                centerY: 0.415,
                radiusX: 0.043,
                radiusY: 0.056,
                outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.24, scaleY: 1.24)
            ),
            maxOffsetRatio: 0.24,
            pupilColorHex: "#14100E",
            irisRingColorHex: "#8A4512",
            highlightColorHex: "#FFFFFF",
            eyelidColorHex: "#DE985A"
        ),
        pettingZone: CornerPetNormalizedRect(minX: 0.30, minY: 0.08, maxX: 0.70, maxY: 0.30),
        earLeftPivot: CornerPetNormalizedPoint(x: 0.355, y: 0.255),
        earRightPivot: CornerPetNormalizedPoint(x: 0.645, y: 0.255),
        pawLeftPivot: CornerPetNormalizedPoint(x: 0.33, y: 0.855),
        pawRightPivot: CornerPetNormalizedPoint(x: 0.67, y: 0.855),
        sidePeek: CornerPetSidePeekSpec(
            image: "corgi-red-scarf/side-peek/body.png",
            baseHeadBodyImage: "corgi-red-scarf/side-peek/base-head-body.png",
            pawUpperImage: "corgi-red-scarf/side-peek/paw-upper.png",
            pawLowerImage: "corgi-red-scarf/side-peek/paw-lower.png",
            pawUpperPivot: CornerPetNormalizedPoint(x: 0.8975, y: 0.4414),
            pawLowerPivot: CornerPetNormalizedPoint(x: 0.8901, y: 0.7159),
            baseWidthPt: 144.0,
            baseHeightPt: 144.0,
            wallAnchorNormalizedX: 0.9375,
            contentStartNormalizedX: 0.4258,
            pawOverhangMaxNormalizedX: 0.9355,
            eyes: CornerPetEyesSpec(
                left: CornerPetEyeSpec(
                    centerX: 0.6784,
                    centerY: 0.4860,
                    radiusX: 0.031,
                    radiusY: 0.033,
                    outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.28, scaleY: 1.28)
                ),
                right: CornerPetEyeSpec(
                    centerX: 0.7838,
                    centerY: 0.3879,
                    radiusX: 0.033,
                    radiusY: 0.031,
                    outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.28, scaleY: 1.28)
                ),
                maxOffsetRatio: 0.24,
                pupilColorHex: "#14100E",
                irisRingColorHex: "#8A4512",
                highlightColorHex: "#FFFFFF",
                eyelidColorHex: "#DC965B"
            ),
            headBaseTiltRadians: -0.724,
            pettingZone: CornerPetNormalizedRect(minX: 0.44, minY: 0.14, maxX: 0.86, maxY: 0.44)
        )
    ))

    /// 内建「极客三色柯基」v3 方案 3 默认规格
    static let defaultCorgiTricolorGeekSpec = makeLayeredCorgiSpec(LayeredCorgiSpecSeed(
        kind: .corgiTricolorGeek,
        displayNameZh: "极客三色柯基",
        displayNameEn: "Tricolor Geek Corgi",
        pawAnchorNormalizedY: 0.9277,
        eyes: CornerPetEyesSpec(
            left: CornerPetEyeSpec(
                centerX: 0.422,
                centerY: 0.436,
                radiusX: 0.038,
                radiusY: 0.049,
                outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.12, scaleY: 1.14)
            ),
            right: CornerPetEyeSpec(
                centerX: 0.578,
                centerY: 0.436,
                radiusX: 0.038,
                radiusY: 0.049,
                outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.12, scaleY: 1.14)
            ),
            maxOffsetRatio: 0.24,
            pupilColorHex: "#14100E",
            irisRingColorHex: "#8A4512",
            highlightColorHex: "#FFFFFF",
            eyelidColorHex: "#3F342E"
        ),
        pettingZone: CornerPetNormalizedRect(minX: 0.29, minY: 0.08, maxX: 0.71, maxY: 0.30),
        earLeftPivot: CornerPetNormalizedPoint(x: 0.35, y: 0.25),
        earRightPivot: CornerPetNormalizedPoint(x: 0.65, y: 0.25),
        pawLeftPivot: CornerPetNormalizedPoint(x: 0.345, y: 0.86),
        pawRightPivot: CornerPetNormalizedPoint(x: 0.655, y: 0.86),
        sidePeek: nil
    ))

    /// 内建「焦糖领结柯基」v3 方案 3 默认规格
    static let defaultCorgiCaramelBowtieSpec = makeLayeredCorgiSpec(LayeredCorgiSpecSeed(
        kind: .corgiCaramelBowtie,
        displayNameZh: "焦糖领结柯基",
        displayNameEn: "Caramel Bowtie Corgi",
        pawAnchorNormalizedY: 0.9277,
        eyes: CornerPetEyesSpec(
            left: CornerPetEyeSpec(
                centerX: 0.427,
                centerY: 0.371,
                radiusX: 0.042,
                radiusY: 0.054,
                outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.24, scaleY: 1.24)
            ),
            right: CornerPetEyeSpec(
                centerX: 0.574,
                centerY: 0.369,
                radiusX: 0.042,
                radiusY: 0.054,
                outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.24, scaleY: 1.24)
            ),
            maxOffsetRatio: 0.24,
            pupilColorHex: "#14100E",
            irisRingColorHex: "#925216",
            highlightColorHex: "#FFFFFF",
            eyelidColorHex: "#DFB17E"
        ),
        pettingZone: CornerPetNormalizedRect(minX: 0.29, minY: 0.07, maxX: 0.71, maxY: 0.28),
        earLeftPivot: CornerPetNormalizedPoint(x: 0.34, y: 0.25),
        earRightPivot: CornerPetNormalizedPoint(x: 0.66, y: 0.25),
        pawLeftPivot: CornerPetNormalizedPoint(x: 0.33, y: 0.865),
        pawRightPivot: CornerPetNormalizedPoint(x: 0.67, y: 0.865),
        sidePeek: nil
    ))
}
