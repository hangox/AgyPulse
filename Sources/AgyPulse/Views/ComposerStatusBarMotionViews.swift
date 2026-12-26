import AgyPulseCore
import AppKit
import QuartzCore
import SwiftUI

/// 宠物位置变化时同步牵引底缘流光的轻量主线程桥梁（避免触发 SwiftUI 视图重建）
@MainActor
final class ComposerStatusBarPetBeamSync {
    var isExternalDriven = false {
        didSet {
            if oldValue != isExternalDriven {
                onDrivenModeChanged?(isExternalDriven)
            }
        }
    }
    var onDrivenModeChanged: ((Bool) -> Void)?
    var onUpdate: ((CGFloat, Float) -> Void)?

    func update(centerX: CGFloat, alpha: Float) {
        onUpdate?(centerX, alpha)
    }
}

/// 输入框顶部状态条底缘柔光扩散、体内斜向折光与顶缘全内反射动画叠加层（GPU 原生 CoreAnimation 驱动，零主线程帧循环）
struct ComposerStatusBarGlowOverlayView: View {
    let activityState: LiveActivityState
    let motionStyle: ComposerStatusBarMotionStyle
    let isDarkBackdrop: Bool
    let cornerRadius: CGFloat
    var virtualTotalWidth: CGFloat?
    var virtualOffsetX: CGFloat = 0
    var petBeamSync: ComposerStatusBarPetBeamSync?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let config = OpticalOverlayConfig(
            activityState: activityState,
            motionStyle: motionStyle,
            isDarkBackdrop: isDarkBackdrop,
            reduceMotion: reduceMotion,
            cornerRadius: cornerRadius,
            virtualTotalWidth: virtualTotalWidth,
            virtualOffsetX: virtualOffsetX
        )
        ComposerStatusBarOpticalHostView(config: config, petBeamSync: petBeamSync)
            .allowsHitTesting(false)
    }
}

private struct OpticalOverlayConfig: Equatable {
    let activityState: LiveActivityState
    let motionStyle: ComposerStatusBarMotionStyle
    let isDarkBackdrop: Bool
    let reduceMotion: Bool
    let cornerRadius: CGFloat
    let virtualTotalWidth: CGFloat?
    let virtualOffsetX: CGFloat
}

private struct OpticalRenderSignature: Equatable {
    let config: OpticalOverlayConfig
    let widthHalfPt: Int
    let heightHalfPt: Int
    let scale: CGFloat
}

private struct ComposerStatusBarOpticalHostView: NSViewRepresentable {
    let config: OpticalOverlayConfig
    let petBeamSync: ComposerStatusBarPetBeamSync?

    func makeNSView(context: Context) -> OpticalBeamCALayerView {
        let view = OpticalBeamCALayerView(frame: .zero)
        view.attachPetBeamSync(petBeamSync)
        view.applyConfig(config)
        return view
    }

    func updateNSView(_ nsView: OpticalBeamCALayerView, context: Context) {
        nsView.attachPetBeamSync(petBeamSync)
        nsView.applyConfig(config)
    }
}

@MainActor
private final class OpticalBeamCALayerView: OverlayMotionView {
    private static let beamAnimKey = "agypulse.statusbar.beam"

    private let beamLayer = CALayer()
    private var currentConfig: OpticalOverlayConfig?
    private var lastSignature: OpticalRenderSignature?
    private weak var petBeamSync: ComposerStatusBarPetBeamSync?
    private var lastExternalCenterX: CGFloat?
    private var lastExternalAlpha: Float = 1.0

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        beamLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer?.addSublayer(beamLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从 Interface Builder 初始化")
    }

    override func layout() {
        super.layout()
        if let currentConfig {
            refreshIfNeeded(currentConfig)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let currentConfig {
            refreshIfNeeded(currentConfig)
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let currentConfig {
            refreshIfNeeded(currentConfig)
        }
    }

    func attachPetBeamSync(_ sync: ComposerStatusBarPetBeamSync?) {
        guard petBeamSync !== sync else { return }
        petBeamSync = sync
        sync?.onDrivenModeChanged = { [weak self] _ in
            guard let self, let currentConfig else { return }
            lastSignature = nil
            refreshIfNeeded(currentConfig)
        }
        sync?.onUpdate = { [weak self] centerX, alpha in
            self?.applyExternalBeamPosition(centerX: centerX, alpha: alpha)
        }
    }

    override func motionChanged() {
        guard let config = currentConfig, petBeamSync?.isExternalDriven != true else { return }
        guard motionEnabled else {
            beamLayer.removeAnimation(forKey: Self.beamAnimKey)
            return
        }
        lastSignature = nil
        refreshIfNeeded(config)
    }

    func applyConfig(_ config: OpticalOverlayConfig) {
        requestsMotion = !config.reduceMotion && config.motionStyle != .off && config.activityState != .idle
        currentConfig = config
        refreshIfNeeded(config)
    }

    private func applyExternalBeamPosition(centerX: CGFloat, alpha: Float) {
        lastExternalCenterX = centerX
        lastExternalAlpha = alpha
        guard petBeamSync?.isExternalDriven == true, !beamLayer.isHidden else { return }
        let targetX = centerX - (currentConfig?.virtualOffsetX ?? 0)
        guard abs(targetX - beamLayer.position.x) >= 0.35 || abs(alpha - beamLayer.opacity) >= 0.01 else {
            return
        }
        // 跟随帧已经做过插值，避免每次位移再叠加隐式动画。
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        beamLayer.position.x = targetX
        beamLayer.opacity = alpha
        CATransaction.commit()
    }

    private func refreshIfNeeded(_ config: OpticalOverlayConfig) {
        let size = bounds.size
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let sig = OpticalRenderSignature(
            config: config,
            widthHalfPt: Int((size.width * 2.0).rounded()),
            heightHalfPt: Int((size.height * 2.0).rounded()),
            scale: scale
        )
        guard sig != lastSignature else { return }
        lastSignature = sig

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = config.cornerRadius
        updateBeamLayer(config: config, size: size, scale: scale)
        CATransaction.commit()
    }

    private func updateBeamLayer(config: OpticalOverlayConfig, size: CGSize, scale: CGFloat) {
        beamLayer.removeAnimation(forKey: Self.beamAnimKey)

        guard config.motionStyle != .off,
              config.activityState != .idle,
              size.width > 4,
              size.height > 4 else {
            beamLayer.isHidden = true
            beamLayer.contents = nil
            return
        }

        let beamTotalWidth = Double(config.virtualTotalWidth ?? size.width)
        let kind = ComposerStatusBarMotionEvaluator.beamMotionKind(for: config.activityState)
        let period = ComposerStatusBarMotionEvaluator.beamPeriodSec(for: config.activityState)
        guard period > 0, beamTotalWidth > 4 else {
            beamLayer.isHidden = true
            beamLayer.contents = nil
            return
        }

        let baseColor = ComposerStatusBarOpticalPalette.resolveCGColor(
            ComposerStatusBarOpticalPalette.color(for: config.activityState, isDark: config.isDarkBackdrop)
        )
        if config.reduceMotion {
            applyStaticFallback(config: config, height: size.height, totalWidth: beamTotalWidth, color: baseColor, scale: scale)
            return
        }

        let widthFactor = kind == .flowRightWide ? 0.42 : 0.30
        let beamW = min(340.0, max(110.0, beamTotalWidth * widthFactor))
        let texSize = CGSize(width: ceil(beamW * 1.24 + 40.0), height: size.height)
        beamLayer.isHidden = false
        beamLayer.bounds = CGRect(origin: .zero, size: texSize)
        beamLayer.contentsScale = scale
        beamLayer.contents = OpticalTextureRenderer.renderMovingBeam(
            OpticalBeamTextureRequest(
                size: texSize, beamWidth: beamW, style: config.motionStyle,
                color: baseColor, isDark: config.isDarkBackdrop, scale: scale
            )
        )
        beamLayer.position = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        if petBeamSync?.isExternalDriven == true {
            beamLayer.position.x = (lastExternalCenterX ?? size.width * 0.5) - config.virtualOffsetX
            beamLayer.opacity = lastExternalAlpha
            return
        }
        let motionSpec = BeamMotionAnimationSpec(
            kind: kind, period: period, totalWidth: beamTotalWidth, beamW: beamW, offsetX: Double(config.virtualOffsetX)
        )
        if motionEnabled { installMotionAnimation(motionSpec) }
    }

    private func applyStaticFallback(
        config: OpticalOverlayConfig,
        height: CGFloat,
        totalWidth: Double,
        color: CGColor,
        scale: CGFloat
    ) {
        let texSize = CGSize(width: totalWidth, height: height)
        beamLayer.isHidden = false
        beamLayer.bounds = CGRect(origin: .zero, size: texSize)
        beamLayer.position = CGPoint(x: totalWidth * 0.5 - Double(config.virtualOffsetX), y: height * 0.5)
        beamLayer.opacity = 1.0
        beamLayer.contentsScale = scale
        beamLayer.contents = OpticalTextureRenderer.renderStaticFallback(
            size: texSize,
            style: config.motionStyle,
            color: color,
            isDark: config.isDarkBackdrop,
            scale: scale
        )
    }

    private func installMotionAnimation(_ spec: BeamMotionAnimationSpec) {
        if spec.kind == .bounce {
            let pad = 10.0
            let usable = max(40.0, spec.totalWidth - pad * 2.0)
            let travelSpan = max(20.0, usable - spec.beamW * 0.90)
            let startX = pad + spec.beamW * 0.45 - spec.offsetX
            let anim = CABasicAnimation(keyPath: "position.x")
            anim.fromValue = startX
            anim.toValue = startX + travelSpan
            anim.duration = spec.period * 0.5
            anim.autoreverses = true
            anim.repeatCount = .infinity
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            anim.isRemovedOnCompletion = false
            beamLayer.opacity = 1.0
            beamLayer.add(anim, forKey: Self.beamAnimKey)
            return
        }

        let startX = -spec.beamW * 0.45 - spec.offsetX
        let endX = spec.totalWidth + spec.beamW * 0.45 - spec.offsetX
        let posAnim = CABasicAnimation(keyPath: "position.x")
        posAnim.fromValue = startX
        posAnim.toValue = endX

        let opAnim = CAKeyframeAnimation(keyPath: "opacity")
        opAnim.keyTimes = [0.0, 0.14, 0.86, 1.0]
        opAnim.values = [0.0, 1.0, 1.0, 0.0]

        let group = CAAnimationGroup()
        group.animations = [posAnim, opAnim]
        group.duration = spec.period
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        beamLayer.opacity = 1.0
        beamLayer.add(group, forKey: Self.beamAnimKey)
    }
}

private struct BeamMotionAnimationSpec {
    let kind: ComposerStatusBarBeamMotionKind
    let period: Double
    let totalWidth: Double
    let beamW: Double
    let offsetX: Double
}

/// 运行态语义色真源收口（严格取自 SemanticTokens 双外观域母本）
enum ComposerStatusBarOpticalPalette {
    static func color(for state: LiveActivityState, isDark: Bool) -> Color {
        switch state {
        case .idle:
            return SemanticTokens.accentSpec.color(isDark: isDark)
        case .thinking, .tool:
            return SemanticTokens.warningSpec.color(isDark: isDark)
        case .streaming:
            return SemanticTokens.successSpec.color(isDark: isDark)
        case .compacting:
            return SemanticTokens.compactingSpec.color(isDark: isDark)
        }
    }

    @MainActor
    static func resolveCGColor(_ color: Color) -> CGColor {
        let nsColor = NSColor(color)
        return nsColor.usingColorSpace(.sRGB)?.cgColor ?? nsColor.cgColor
    }
}
