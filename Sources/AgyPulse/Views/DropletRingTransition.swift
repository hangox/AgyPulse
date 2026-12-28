import AgyPulseCore
import SwiftUI

/// 仅在可见弧线变化时插值。不可见时忽略告警颜色变化。
struct DropletArc: Equatable {
    let trim: Double
    let alpha: Double
    let color: RGBAColorSpec

    init(trim: Double?, color: RGBAColorSpec) {
        self.trim = trim ?? 0
        alpha = trim == nil ? 0 : 1
        self.color = trim == nil ? RGBAColorSpec(red: 0, green: 0, blue: 0) : color
    }

    private init(trim: Double, alpha: Double, color: RGBAColorSpec) {
        self.trim = trim
        self.alpha = alpha
        self.color = color
    }

    func interpolated(to end: Self, fraction: Double) -> Self {
        if fraction <= 0 { return self }
        if fraction >= 1 { return end }
        func channel(_ lhs: UInt8, _ rhs: UInt8) -> UInt8 {
            UInt8((Double(lhs) + (Double(rhs) - Double(lhs)) * fraction).rounded())
        }
        let mixed = RGBAColorSpec(
            red: channel(color.red, end.color.red), green: channel(color.green, end.color.green),
            blue: channel(color.blue, end.color.blue), alpha: color.alpha + (end.color.alpha - color.alpha) * fraction
        )
        return Self(
            trim: trim + (end.trim - trim) * fraction,
            alpha: alpha + (end.alpha - alpha) * fraction,
            color: alpha == 0 ? end.color : (end.alpha == 0 ? color : mixed)
        )
    }
}

/// 限定外环自身的动画寿命，避免隐式弹簧反复驱动整张玻璃画布布局。
struct DropletRingTransition<Content: View>: View {
    let target: DropletArc
    let reduceMotion: Bool
    @ViewBuilder let content: (DropletArc) -> Content
    @State private var presentation: DropletArc?

    var body: some View {
        content(reduceMotion ? target : (presentation ?? target))
            .task(id: reduceMotion ? nil : target) {
                guard !reduceMotion, let start = presentation, start != target else {
                    presentation = target
                    return
                }
                let spring = Spring(response: 0.36, dampingRatio: 0.86)
                let began = CACurrentMediaTime()
                // 使用实时时间求值，主线程繁忙时跳过错过的帧，不补发。新值到来由 SwiftUI 取消旧任务。
                while !Task.isCancelled {
                    let elapsed = CACurrentMediaTime() - began
                    guard elapsed < 0.4 else { break }
                    let value = spring.value(fromValue: 0.0, toValue: 1.0, initialVelocity: 0.0, time: elapsed)
                    let frame = start.interpolated(to: target, fraction: value)
                    if frame != presentation { presentation = frame }
                    try? await Task.sleep(for: .seconds(1.0 / 60.0))
                }
                if !Task.isCancelled { presentation = target }
            }
    }
}
