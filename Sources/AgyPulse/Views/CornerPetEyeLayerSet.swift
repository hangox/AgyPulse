import AgyPulseCore
import AppKit
import QuartzCore

/// 单只眼睛对应的 Core Animation GPU 图层集合
///
/// 采用「底层球面活眼 + 顶层物理渐变羽化眼睑」协同结构：
/// 1. `containerLayer`（`clipMaskLayer` 贴合眼眶）位于抠孔底图之下，承载球面巩膜、追踪虹膜/瞳孔、双高光与上眼窝柔影；
///    当闭眼接近完整闭合（`closure >= 0.72`）时平滑淡出，彻底熄灭底层白底防止抗锯齿白缝漏出。
/// 2. `eyelidOuterLayer` 位于底图正上方，按各品种实测外扩尺寸覆盖全眼眶/虹膜/眼白，
///    通过余弦软边椭圆遮罩（`outerFeatherMaskLayer`）与 3D 纵向毛色渐变自然融入眼周毛发。
@MainActor
final class CornerPetEyeLayerSet {
    let containerLayer = CALayer()
    let clipMaskLayer = CAShapeLayer()
    let scleraBackdropLayer = CAGradientLayer()
    let irisLayer = CAGradientLayer()
    let pupilLayer = CAShapeLayer()
    let primaryHighlightLayer = CAShapeLayer()
    let secondaryHighlightLayer = CAShapeLayer()
    let upperSocketShadowLayer = CAGradientLayer()

    let eyelidOuterLayer = CALayer()
    let outerFeatherMaskLayer = CALayer()
    let outerUpperGradientLayer = CAGradientLayer()
    let outerLowerGradientLayer = CAGradientLayer()
    let outerUpperEyelidLayer = CAShapeLayer()
    let outerLowerEyelidLayer = CAShapeLayer()
    let lashArcLayer = CAShapeLayer()

    var outerInnerEyeRect = CGRect.zero
    var customIrisRadiusRatio: CGFloat?
    var customPupilRadiusRatio: CGFloat?
    var lastPupilCenter: CGPoint?
    var lastPupilRadius: CGFloat = -1
    var lastIsCorgi: Bool?
    var lastOuterClosure: Double = -1
    var lastOuterEyelidStyle: CornerPetEyelidStyle?

    init() {
        setupContainerLayers()
        setupOuterEyelidLayers()
    }

    /// 绑定角色纹理与虹膜/瞳孔/高光/眼睑渐变配色（支持 `eyeOverride.irisRingColorHex` 单眼异瞳独立配色）
    func applyAppearance(eyes: CornerPetEyesSpec, isCorgi: Bool, eyeOverride: CornerPetEyeSpec? = nil) {
        applyIrisAndScleraColors(eyes: eyes, isCorgi: isCorgi, eyeOverride: eyeOverride)
        customIrisRadiusRatio = eyes.irisRadiusRatio.map { CGFloat($0) }
        customPupilRadiusRatio = eyes.pupilRadiusRatio.map { CGFloat($0) }

        pupilLayer.fillColor = CornerPetColorTools.cgColor(
            fromHex: eyes.pupilColorHex,
            fallback: NSColor.black.cgColor
        )
        let highlight = CornerPetColorTools.cgColor(
            fromHex: eyes.highlightColorHex,
            fallback: NSColor.white.cgColor
        )
        primaryHighlightLayer.fillColor = highlight
        secondaryHighlightLayer.fillColor = highlight.copy(alpha: 0.82) ?? highlight

        applyEyelidColors(eyelidColorHex: eyes.eyelidColorHex)
        resetDirtyCaches()
    }

    private func applyIrisAndScleraColors(
        eyes: CornerPetEyesSpec,
        isCorgi: Bool,
        eyeOverride: CornerPetEyeSpec?
    ) {
        let overrideHex = eyeOverride?.irisRingColorHex
        let irisRing = CornerPetColorTools.cgColor(
            fromHex: overrideHex ?? eyes.irisRingColorHex,
            fallback: NSColor.systemGreen.cgColor
        )
        let useScaledIris = overrideHex != nil || eyes.scleraColorHex != nil || eyes.irisRadiusRatio != nil
        let irisDarkCenter = useScaledIris
            ? CornerPetColorTools.scaledColor(irisRing, multiplier: 0.60)
            : CornerPetColorTools.cgColor(
                fromHex: isCorgi ? "#4A2209" : "#153D20",
                fallback: NSColor.darkGray.cgColor
            )
        let irisOuterRim = useScaledIris
            ? CornerPetColorTools.scaledColor(irisRing, multiplier: 0.34)
            : CornerPetColorTools.cgColor(
                fromHex: isCorgi ? "#2E1204" : "#4A3806",
                fallback: NSColor.black.cgColor
            )

        if isCorgi {
            if let scleraHex = eyes.scleraColorHex {
                let scleraBase = CornerPetColorTools.cgColor(
                    fromHex: scleraHex,
                    fallback: NSColor.white.cgColor
                )
                scleraBackdropLayer.colors = [
                    CornerPetColorTools.scaledColor(scleraBase, multiplier: 1.06),
                    scleraBase,
                    CornerPetColorTools.scaledColor(scleraBase, multiplier: 0.76),
                ]
                scleraBackdropLayer.locations = [0.0, 0.72, 1.0]
            } else {
                scleraBackdropLayer.colors = [
                    CornerPetColorTools.cgColor(fromHex: "#FDFBF9", fallback: NSColor.white.cgColor),
                    CornerPetColorTools.cgColor(fromHex: "#F1EAE3", fallback: NSColor.white.cgColor),
                    CornerPetColorTools.cgColor(fromHex: "#CFC0B2", fallback: NSColor.lightGray.cgColor),
                ]
                scleraBackdropLayer.locations = [0.0, 0.74, 1.0]
            }
        } else {
            scleraBackdropLayer.colors = [irisDarkCenter, irisRing, irisOuterRim]
            scleraBackdropLayer.locations = [0.0, 0.62, 1.0]
        }

        irisLayer.colors = [irisDarkCenter, irisRing, irisOuterRim]
        irisLayer.locations = [0.0, 0.62, 1.0]
    }

    /// 根据舞台尺寸与精灵偏移量定位眼眶裁剪区与顶层羽化外眼睑容器
    func layout(spec: CornerPetEyeSpec, stageSize: CGSize, originOffset: CGPoint = .zero) {
        let rx = CGFloat(spec.radiusX) * stageSize.width * 1.04
        let ry = CGFloat(spec.radiusY) * stageSize.height * 1.04
        let centerX = originOffset.x + CGFloat(spec.centerX) * stageSize.width
        let centerY = originOffset.y + CGFloat(spec.centerY) * stageSize.height

        let eyeBox = CGRect(x: centerX - rx, y: centerY - ry, width: rx * 2, height: ry * 2)
        containerLayer.frame = eyeBox
        clipMaskLayer.frame = containerLayer.bounds
        clipMaskLayer.path = CGPath(ellipseIn: containerLayer.bounds, transform: nil)
        scleraBackdropLayer.frame = containerLayer.bounds
        upperSocketShadowLayer.frame = CGRect(
            x: 0,
            y: 0,
            width: eyeBox.width,
            height: max(2.0, eyeBox.height * 0.30)
        )

        let cover = spec.outerCover ?? CornerPetOuterEyelidCoverSpec()
        let outerRx = CGFloat(spec.radiusX * cover.scaleX) * stageSize.width
        let outerRy = CGFloat(spec.radiusY * cover.scaleY) * stageSize.height
        let outerCenterX = centerX + CGFloat(cover.offsetX) * stageSize.width
        let outerCenterY = centerY + CGFloat(cover.offsetY) * stageSize.height
        let outerBox = CGRect(
            x: outerCenterX - outerRx,
            y: outerCenterY - outerRy,
            width: outerRx * 2,
            height: outerRy * 2
        )
        eyelidOuterLayer.frame = outerBox
        let outerBounds = eyelidOuterLayer.bounds
        outerFeatherMaskLayer.frame = outerBounds
        outerUpperGradientLayer.frame = outerBounds
        outerLowerGradientLayer.frame = outerBounds
        outerUpperEyelidLayer.frame = outerBounds
        outerLowerEyelidLayer.frame = outerBounds
        lashArcLayer.frame = outerBounds

        // 微笑与眨眼弧线对齐真实眼眶宽度，避免外扩羽化区域过大时线跨半脸
        let lashW = min(outerBox.width * 0.72, eyeBox.width * 1.12)
        let lashH = min(outerBox.height * 0.72, eyeBox.height * 1.10)
        outerInnerEyeRect = CGRect(
            x: (centerX - outerBox.minX) - lashW * 0.5,
            y: (centerY - outerBox.minY) - lashH * 0.5,
            width: lashW,
            height: lashH
        )

        resetDirtyCaches()
    }

    /// 仅更新静态图/无抠孔底图的顶层羽化眼睑开合度与闭合样式
    func updateEyelidOnly(closure: Double, isHappySquint: Bool, eyelidStyle: CornerPetEyelidStyle? = nil) {
        let style = eyelidStyle ?? (isHappySquint ? .happyArc : .naturalBlink)
        updateOuterEyelid(closure: closure, style: style)
    }

    /// 根据渲染快照直接同步顶层羽化眼睑开合度与性格样式
    func updateEyelidOnly(snapshot: CornerPetRenderSnapshot) {
        updateOuterEyelid(closure: snapshot.eyelidClosure, style: snapshot.eyelidStyle)
    }

    /// 更新当前帧虹膜/瞳孔追踪、缩放倍率及顶层羽化物理上下眼睑
    func updateFrame(
        offsetNormalized: CGPoint,
        snapshot: CornerPetRenderSnapshot,
        stageSize: CGSize,
        isCorgi: Bool
    ) {
        let box = containerLayer.bounds
        guard box.width > 1, box.height > 1 else { return }

        let eyeHalfMin = min(box.width, box.height) * 0.5
        let irisRadius = eyeHalfMin * (customIrisRadiusRatio ?? (isCorgi ? 0.86 : 0.96))
        let pupilBaseRadius = eyeHalfMin * (customPupilRadiusRatio ?? (isCorgi ? 0.50 : 0.56))
        let pupilRadius = pupilBaseRadius * CGFloat(snapshot.pupilScale)
        let center = CGPoint(
            x: box.midX + CGFloat(offsetNormalized.x) * stageSize.width,
            y: box.midY + CGFloat(offsetNormalized.y) * stageSize.height
        )

        updatePupilAndIrisIfNeeded(
            center: center,
            irisRadius: irisRadius,
            pupilRadius: pupilRadius,
            isCorgi: isCorgi
        )

        let closure = min(max(snapshot.eyelidClosure, 0.0), 1.0)
        let scleraFade: Double = closure <= 0.72 ? 1.0 : max(0.0, 1.0 - (closure - 0.72) / 0.14)
        containerLayer.applyOpacity(Float(scleraFade))
        updateOuterEyelid(closure: closure, style: snapshot.eyelidStyle)
    }

    func resetDirtyCaches() {
        lastPupilCenter = nil
        lastPupilRadius = -1
        lastIsCorgi = nil
        lastOuterClosure = -1
        lastOuterEyelidStyle = nil
    }
}

private extension CornerPetEyeLayerSet {
    static let disabledLayerActions: [String: CAAction] = [
        "bounds": NSNull(),
        "position": NSNull(),
        "frame": NSNull(),
        "path": NSNull(),
        "opacity": NSNull(),
        "hidden": NSNull(),
        "contents": NSNull(),
    ]

    func setupContainerLayers() {
        containerLayer.mask = clipMaskLayer
        containerLayer.actions = Self.disabledLayerActions
        scleraBackdropLayer.type = .radial
        scleraBackdropLayer.startPoint = CGPoint(x: 0.48, y: 0.46)
        scleraBackdropLayer.endPoint = CGPoint(x: 1.0, y: 1.0)

        irisLayer.type = .radial
        irisLayer.startPoint = CGPoint(x: 0.5, y: 0.46)
        irisLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        irisLayer.masksToBounds = true

        upperSocketShadowLayer.type = .axial
        upperSocketShadowLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        upperSocketShadowLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        upperSocketShadowLayer.colors = [
            NSColor.black.withAlphaComponent(0.18).cgColor,
            NSColor.black.withAlphaComponent(0.0).cgColor,
        ]

        containerLayer.addSublayer(scleraBackdropLayer)
        containerLayer.addSublayer(irisLayer)
        containerLayer.addSublayer(pupilLayer)
        containerLayer.addSublayer(primaryHighlightLayer)
        containerLayer.addSublayer(secondaryHighlightLayer)
        containerLayer.addSublayer(upperSocketShadowLayer)
    }

    func setupOuterEyelidLayers() {
        outerFeatherMaskLayer.contents = CornerPetColorTools.sharedEyelidFeatherMask
        outerFeatherMaskLayer.contentsGravity = .resize
        outerFeatherMaskLayer.actions = Self.disabledLayerActions

        eyelidOuterLayer.masksToBounds = true
        eyelidOuterLayer.mask = outerFeatherMaskLayer
        eyelidOuterLayer.opacity = 0
        eyelidOuterLayer.actions = Self.disabledLayerActions

        configureLidGradient(outerUpperGradientLayer, maskLayer: outerUpperEyelidLayer)
        configureLidGradient(outerLowerGradientLayer, maskLayer: outerLowerEyelidLayer)

        lashArcLayer.fillColor = NSColor.clear.cgColor
        lashArcLayer.lineCap = .round
        lashArcLayer.lineJoin = .round
        lashArcLayer.isHidden = true
        lashArcLayer.actions = Self.disabledLayerActions

        eyelidOuterLayer.addSublayer(outerUpperGradientLayer)
        eyelidOuterLayer.addSublayer(outerLowerGradientLayer)
        eyelidOuterLayer.addSublayer(lashArcLayer)
    }

    func configureLidGradient(_ gradient: CAGradientLayer, maskLayer: CAShapeLayer) {
        gradient.type = .axial
        gradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        gradient.mask = maskLayer
        gradient.isHidden = true
        gradient.actions = Self.disabledLayerActions
        maskLayer.fillColor = NSColor.black.cgColor
        maskLayer.actions = Self.disabledLayerActions
    }

    func updatePupilAndIrisIfNeeded(
        center: CGPoint,
        irisRadius: CGFloat,
        pupilRadius: CGFloat,
        isCorgi: Bool
    ) {
        let moved = lastPupilCenter.map {
            abs($0.x - center.x) > 0.05 || abs($0.y - center.y) > 0.05
        } ?? true
        let radiusChanged = abs(lastPupilRadius - pupilRadius) > 0.05 || lastIsCorgi != isCorgi
        guard moved || radiusChanged else { return }

        lastPupilCenter = center
        lastPupilRadius = pupilRadius
        lastIsCorgi = isCorgi

        irisLayer.frame = CGRect(
            x: center.x - irisRadius,
            y: center.y - irisRadius,
            width: irisRadius * 2,
            height: irisRadius * 2
        )
        irisLayer.cornerRadius = irisRadius

        pupilLayer.path = CGPath(
            ellipseIn: CGRect(
                x: center.x - pupilRadius,
                y: center.y - pupilRadius,
                width: pupilRadius * 2,
                height: pupilRadius * 2
            ),
            transform: nil
        )

        let hi1Radius = irisRadius * 0.24
        primaryHighlightLayer.path = CGPath(
            ellipseIn: CGRect(
                x: center.x - irisRadius * 0.34 - hi1Radius,
                y: center.y - irisRadius * 0.38 - hi1Radius,
                width: hi1Radius * 2,
                height: hi1Radius * 2
            ),
            transform: nil
        )

        let hi2Radius = irisRadius * 0.105
        secondaryHighlightLayer.path = CGPath(
            ellipseIn: CGRect(
                x: center.x + irisRadius * 0.34 - hi2Radius,
                y: center.y + irisRadius * 0.36 - hi2Radius,
                width: hi2Radius * 2,
                height: hi2Radius * 2
            ),
            transform: nil
        )
    }
}
