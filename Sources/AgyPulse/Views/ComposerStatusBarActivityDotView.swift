import AgyPulseCore
import AppKit
import QuartzCore
import SwiftUI

/// 6pt 状态条活动圆点（待机完全静止，活跃态由 GPU CoreAnimation 独立驱动呼吸与外晕扩散，零主线程帧循环）
struct ComposerStatusBarActivityDotView: View {
    let activityState: LiveActivityState
    let motionStyle: ComposerStatusBarMotionStyle
    let isDarkBackdrop: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let config = ActivityDotRenderConfig(
            activityState: activityState,
            motionStyle: motionStyle,
            isDarkBackdrop: isDarkBackdrop,
            reduceMotion: reduceMotion
        )
        Color.clear
            .frame(width: 6, height: 6)
            .overlay {
                ComposerStatusBarDotHostView(config: config)
                    .frame(width: 14, height: 14)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct ActivityDotRenderConfig: Equatable {
    let activityState: LiveActivityState
    let motionStyle: ComposerStatusBarMotionStyle
    let isDarkBackdrop: Bool
    let reduceMotion: Bool
}

private struct ActivityDotRenderSignature: Equatable {
    let config: ActivityDotRenderConfig
    let scale: CGFloat
}

private struct ComposerStatusBarDotHostView: NSViewRepresentable {
    let config: ActivityDotRenderConfig

    func makeNSView(context: Context) -> ActivityDotCALayerView {
        let view = ActivityDotCALayerView(frame: CGRect(x: 0, y: 0, width: 14, height: 14))
        view.applyConfig(config)
        return view
    }

    func updateNSView(_ nsView: ActivityDotCALayerView, context: Context) {
        nsView.applyConfig(config)
    }
}

@MainActor
private final class ActivityDotCALayerView: NSView {
    private static let viewCenter = CGPoint(x: 7, y: 7)
    private static let coreRect = CGRect(x: 0, y: 0, width: 6, height: 6)
    private static let breathAnimKey = "agypulse.dot.breath"
    private static let haloAnimKey = "agypulse.dot.halo"

    private let glowLayer = CALayer()
    private let haloLayer = CAShapeLayer()
    private let coreLayer = CAShapeLayer()

    private var currentConfig: ActivityDotRenderConfig?
    private var lastSignature: ActivityDotRenderSignature?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        setupLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从 Interface Builder 初始化")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let currentConfig {
            applyConfig(currentConfig)
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let currentConfig {
            applyConfig(currentConfig)
        }
    }

    func applyConfig(_ config: ActivityDotRenderConfig) {
        currentConfig = config
        let scale = resolvedBackingScale()
        let signature = ActivityDotRenderSignature(config: config, scale: scale)
        guard signature != lastSignature else { return }
        lastSignature = signature

        let dotColor = ComposerStatusBarOpticalPalette.color(for: config.activityState, isDark: config.isDarkBackdrop)
        let cgDotColor = ComposerStatusBarOpticalPalette.resolveCGColor(dotColor)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateStaticGeometryAndColors(config: config, cgColor: cgDotColor, scale: scale)
        updateAnimations(config: config)
        CATransaction.commit()
    }

    private func setupLayers() {
        let circlePath = CGPath(ellipseIn: Self.coreRect, transform: nil)
        glowLayer.bounds = CGRect(x: 0, y: 0, width: 11, height: 11)
        glowLayer.position = Self.viewCenter

        haloLayer.bounds = Self.coreRect
        haloLayer.position = Self.viewCenter
        haloLayer.path = circlePath
        haloLayer.fillColor = nil
        haloLayer.lineWidth = 1.0

        coreLayer.bounds = Self.coreRect
        coreLayer.position = Self.viewCenter
        coreLayer.path = circlePath

        layer?.addSublayer(glowLayer)
        layer?.addSublayer(haloLayer)
        layer?.addSublayer(coreLayer)
    }

    private func updateStaticGeometryAndColors(
        config: ActivityDotRenderConfig,
        cgColor: CGColor,
        scale: CGFloat
    ) {
        coreLayer.fillColor = cgColor
        haloLayer.strokeColor = cgColor
        if config.activityState == .idle {
            glowLayer.isHidden = true
            glowLayer.contents = nil
        } else {
            glowLayer.isHidden = false
            glowLayer.contentsScale = scale
            glowLayer.contents = makeGlowImage(cgColor: cgColor, isDark: config.isDarkBackdrop, scale: scale)
        }
    }

    private func updateAnimations(config: ActivityDotRenderConfig) {
        coreLayer.removeAnimation(forKey: Self.breathAnimKey)
        haloLayer.removeAnimation(forKey: Self.haloAnimKey)

        let shouldAnimate = !config.reduceMotion
            && config.motionStyle != .off
            && config.activityState != .idle
        guard shouldAnimate,
              let period = ComposerStatusBarMotionEvaluator.dotBreathPeriodSec(for: config.activityState),
              period > 0 else {
            coreLayer.opacity = 1.0
            haloLayer.isHidden = true
            return
        }

        let breath = CABasicAnimation(keyPath: "opacity")
        breath.fromValue = resolvedMinDotOpacity(for: config.activityState)
        breath.toValue = 1.0
        breath.duration = period * 0.5
        breath.autoreverses = true
        breath.repeatCount = .infinity
        breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breath.isRemovedOnCompletion = false
        coreLayer.opacity = 1.0
        coreLayer.add(breath, forKey: Self.breathAnimKey)

        let scaleAnim = CABasicAnimation(keyPath: "transform.scale")
        scaleAnim.fromValue = 0.75
        scaleAnim.toValue = 1.90
        scaleAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)

        let opacityAnim = CAKeyframeAnimation(keyPath: "opacity")
        opacityAnim.keyTimes = [0.0, 0.08, 1.0]
        opacityAnim.values = [0.0, 0.48, 0.0]

        let group = CAAnimationGroup()
        group.animations = [scaleAnim, opacityAnim]
        group.duration = period
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        haloLayer.isHidden = false
        haloLayer.opacity = 0.0
        haloLayer.add(group, forKey: Self.haloAnimKey)
    }

    private func resolvedMinDotOpacity(for state: LiveActivityState) -> Float {
        switch state {
        case .idle:
            return 1.0
        case .thinking, .tool:
            return 0.54
        case .streaming:
            return 0.60
        case .compacting:
            return 0.58
        }
    }

    private func resolvedBackingScale() -> CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
    }

    private func makeGlowImage(cgColor: CGColor, isDark: Bool, scale: CGFloat) -> CGImage? {
        let sizePt: CGFloat = 11
        let px = max(1, Int((sizePt * scale).rounded()))
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: px,
            height: px,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.scaleBy(x: scale, y: scale)
        let peakAlpha: CGFloat = isDark ? 0.42 : 0.34
        let c0 = cgColor.copy(alpha: peakAlpha) ?? cgColor
        let c1 = cgColor.copy(alpha: 0.0) ?? cgColor
        let colors = [c0, c1] as CFArray
        let locations: [CGFloat] = [0.0, 1.0]
        guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: locations) else {
            return nil
        }
        let center = CGPoint(x: sizePt * 0.5, y: sizePt * 0.5)
        ctx.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 2.0,
            endCenter: center,
            endRadius: 5.5,
            options: [.drawsBeforeStartLocation]
        )
        return ctx.makeImage()
    }
}
