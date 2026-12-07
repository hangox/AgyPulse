import Foundation

public extension CornerPetRigManifest {
    /// 内建「金渐层大猫」侧边专属歪头 + 活体眼球 + 上下独立双斜爪扶框规格
    static let defaultGoldenCatSidePeek = CornerPetSidePeekSpec(
        image: "golden-cat/side-peek/body.png",
        baseHeadBodyImage: "golden-cat/side-peek/base-head-body.png",
        pawUpperImage: "golden-cat/side-peek/paw-upper.png",
        pawLowerImage: "golden-cat/side-peek/paw-lower.png",
        pawUpperPivot: CornerPetNormalizedPoint(x: 0.8594, y: 0.4424),
        pawLowerPivot: CornerPetNormalizedPoint(x: 0.8501, y: 0.7744),
        baseWidthPt: 144.0,
        baseHeightPt: 144.0,
        wallAnchorNormalizedX: 0.9375,
        contentStartNormalizedX: 0.3359,
        pawOverhangMaxNormalizedX: 0.9375,
        eyes: CornerPetEyesSpec(
            left: CornerPetEyeSpec(
                centerX: 0.5832,
                centerY: 0.4563,
                radiusX: 0.0432,
                radiusY: 0.039,
                outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.4, scaleY: 1.48, offsetX: 0.0, offsetY: 0.002)
            ),
            right: CornerPetEyeSpec(
                centerX: 0.7228,
                centerY: 0.3672,
                radiusX: 0.0408,
                radiusY: 0.0373,
                outerCover: CornerPetOuterEyelidCoverSpec(scaleX: 1.4, scaleY: 1.48, offsetX: 0.0, offsetY: 0.002)
            ),
            maxOffsetRatio: 0.24,
            pupilColorHex: "#14100E",
            irisRingColorHex: "#7A6505",
            highlightColorHex: "#FFFFFF",
            eyelidColorHex: "#F0A964"
        ),
        headBaseTiltRadians: -0.5683,
        pettingZone: CornerPetNormalizedRect(minX: 0.44, minY: 0.14, maxX: 0.88, maxY: 0.46)
    )
}
