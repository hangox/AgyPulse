import AgyPulseCore
import AppKit
import SwiftUI

/// 只让文字层执行推入动画。玻璃、阴影和水滴不参与逐帧过渡。
struct TaskHintTimelineContent<Content: View>: NSViewRepresentable {
    let hint: DropletTaskHint
    let spec: DropletTaskHintLayoutSpec
    let dark: Bool
    let reduceMotion: Bool
    let content: Content

    struct Presentation: Equatable {
        let hint: DropletTaskHint
        let width: CGFloat
        let bodyLines: Int
        let footerLines: Int
        let dark: Bool
    }

    final class Coordinator {
        var last: Presentation?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private var presentation: Presentation {
        Presentation(
            hint: hint, width: spec.cardWidth, bodyLines: spec.timelineBodyLineLimit,
            footerLines: spec.headerAndFooterLineLimit, dark: dark
        )
    }

    private var row: AnyView {
        AnyView(content
            .frame(width: spec.cardWidth - DropletTaskHintLayoutPlanner.horizontalContentPadding, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.colorScheme, dark ? .dark : .light))
    }

    func makeNSView(context: Context) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: row)
        host.wantsLayer = true
        context.coordinator.last = presentation
        return host
    }

    func updateNSView(_ host: NSHostingView<AnyView>, context: Context) {
        let previous = context.coordinator.last
        let next = presentation
        guard previous != next else { return }
        context.coordinator.last = next
        if let previous, host.window != nil, previous.hint.semanticKey != hint.semanticKey || previous.width != next.width {
            let transition = CATransition()
            let slide = !reduceMotion && previous.width == next.width
            transition.type = slide ? .push : .fade
            if slide { transition.subtype = .fromBottom }
            transition.duration = slide ? 0.36 : 0.16
            transition.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            host.layer?.add(transition, forKey: "step")
        }
        host.rootView = row
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSHostingView<AnyView>, context: Context) -> CGSize? {
        nsView.fittingSize
    }
}

/// 在紧凑画布退场的保留期内由合成器完成淡出，避免 SwiftUI 逐帧重排玻璃与阴影。
struct TaskHintTimelineSurface: NSViewRepresentable {
    let hint: DropletTaskHint?
    let spec: DropletTaskHintLayoutSpec
    let dark: Bool
    let ghosted: Bool
    @Environment(\.liquidGlassIntensity) private var intensity

    final class Coordinator {
        var visible = false
        var row: DropletTaskHint?
        var spec: DropletTaskHintLayoutSpec?
        var dark = false
        var intensity: LiquidGlassIntensity?
        var ghosted = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSHostingView<AnyView> {
        let view = NSHostingView(rootView: AnyView(EmptyView()))
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSHostingView<AnyView>, context: Context) {
        let cache = context.coordinator
        if let hint, cache.row != hint || cache.spec != spec || cache.dark != dark || cache.intensity != intensity {
            cache.row = hint
            cache.spec = spec
            cache.dark = dark
            cache.intensity = intensity
            view.rootView = AnyView(
                DropletTaskHintPillView(hint: hint, isDarkBackdrop: dark, layoutSpec: spec)
                    .environment(\.liquidGlassIntensity, intensity)
                    .fixedSize()
            )
        }
        let visible = hint != nil
        guard visible != cache.visible || ghosted != cache.ghosted else { return }
        let target: Float = visible ? (ghosted ? 0.14 : 1) : 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = cache.visible ? (view.layer?.presentation()?.opacity ?? view.layer?.opacity) : 0
        fade.toValue = target
        fade.duration = visible == cache.visible ? 0.18 : 0.22
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        view.alphaValue = CGFloat(target)
        view.layer?.add(fade, forKey: "visibility")
        cache.visible = visible
        cache.ghosted = ghosted
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSHostingView<AnyView>, context: Context) -> CGSize? {
        nsView.fittingSize
    }
}
