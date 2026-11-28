import AgyPulseCore
import SwiftUI

/// 零内存泄漏的按位滚轮数字文本视图（纯 GPU 位移合成，静止态零额外图层开销）
struct RollingDigitText: View {
    let text: String
    let font: Font
    let fontSize: CGFloat
    let color: Color
    let isAnimated: Bool
    let minimumScaleFactor: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var renderedText: String
    @State private var activeDirection: RollingDigitDirection

    init(
        text: String,
        font: Font,
        fontSize: CGFloat,
        color: Color,
        isAnimated: Bool = true,
        minimumScaleFactor: CGFloat = 1.0
    ) {
        self.text = text
        self.font = font
        self.fontSize = fontSize
        self.color = color
        self.isAnimated = isAnimated
        self.minimumScaleFactor = minimumScaleFactor
        _renderedText = State(initialValue: text)
        _activeDirection = State(initialValue: .up)
    }

    var body: some View {
        Group {
            if RollingDigitPlanner.containsDigits(renderedText) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ForEach(RollingDigitPlanner.tokenize(renderedText)) { token in
                        switch token.kind {
                        case let .staticText(segment):
                            Text(verbatim: segment)
                                .contentTransition(.identity)
                        case let .digit(ch):
                            RollingDigitCell(
                                digit: ch,
                                direction: activeDirection,
                                travel: fontSize * 0.72,
                                isAnimated: isAnimated && !reduceMotion
                            )
                        }
                    }
                }
            } else {
                Text(verbatim: renderedText)
                    .contentTransition(.identity)
            }
        }
        .font(font)
        .monospacedDigit()
        .foregroundStyle(color)
        .lineLimit(1)
        .minimumScaleFactor(minimumScaleFactor)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(renderedText)
        .onChange(of: text) { _, nextText in
            guard nextText != renderedText else { return }
            activeDirection = RollingDigitPlanner.direction(from: renderedText, to: nextText)
            renderedText = nextText
        }
    }
}

/// 单个数字字符的垂直滚轮槽位，静止态仅渲染单 `Text` 保持基线与等宽字宽一致
private struct RollingDigitCell: View {
    let digit: Character
    let direction: RollingDigitDirection
    let travel: CGFloat
    let isAnimated: Bool

    @State private var displayedDigit: Character
    @State private var outgoingDigit: Character?
    @State private var progress: CGFloat = 1.0
    @State private var activeDirection: RollingDigitDirection = .up
    @State private var animationGeneration: UInt64 = 0
    @State private var cleanupTask: Task<Void, Never>?

    init(
        digit: Character,
        direction: RollingDigitDirection,
        travel: CGFloat,
        isAnimated: Bool
    ) {
        self.digit = digit
        self.direction = direction
        self.travel = travel
        self.isAnimated = isAnimated
        _displayedDigit = State(initialValue: digit)
    }

    var body: some View {
        Text(verbatim: String(displayedDigit))
            .contentTransition(.identity)
            .opacity(outgoingDigit == nil ? 1.0 : 0.0)
            .overlay {
                if let outgoing = outgoingDigit {
                    let dirSign: CGFloat = activeDirection == .up ? 1.0 : -1.0
                    ZStack {
                        Text(verbatim: String(outgoing))
                            .contentTransition(.identity)
                            .offset(y: -dirSign * travel * progress)
                            .opacity(Double(1.0 - progress))

                        Text(verbatim: String(displayedDigit))
                            .contentTransition(.identity)
                            .offset(y: dirSign * travel * (1.0 - progress))
                            .opacity(Double(progress))
                    }
                }
            }
            .clipped()
            .onChange(of: digit) { _, nextDigit in
                handleDigitChange(nextDigit)
            }
            .onDisappear {
                cleanupTask?.cancel()
                cleanupTask = nil
                outgoingDigit = nil
                progress = 1.0
            }
    }

    private func handleDigitChange(_ nextDigit: Character) {
        guard nextDigit != displayedDigit else { return }
        cleanupTask?.cancel()
        cleanupTask = nil

        guard isAnimated else {
            outgoingDigit = nil
            displayedDigit = nextDigit
            progress = 1.0
            return
        }

        animationGeneration &+= 1
        let gen = animationGeneration
        outgoingDigit = displayedDigit
        displayedDigit = nextDigit
        activeDirection = direction

        // 先在无动画事务中重置偏移起点，确保双槽在下一 RunLoop 稳定起点后再触发弹簧位移
        var resetTx = Transaction()
        resetTx.disablesAnimations = true
        withTransaction(resetTx) {
            progress = 0.0
        }

        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard animationGeneration == gen else { return }
                let anim = Animation.spring(
                    duration: AgyMotion.rollingDigitDuration,
                    bounce: AgyMotion.rollingDigitBounce
                )
                withAnimation(anim) {
                    progress = 1.0
                }
            }
        }

        let delayMs = Int((AgyMotion.rollingDigitDuration + 0.10) * 1000)
        cleanupTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, animationGeneration == gen else { return }
            outgoingDigit = nil
            cleanupTask = nil
        }
    }
}
