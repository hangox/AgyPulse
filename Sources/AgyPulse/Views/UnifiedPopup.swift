import AgyPulseCore
import SwiftUI

extension DropletRecapPayload {
    var unifiedSummary: String {
        if let narrative = narrativeText?.trimmingCharacters(in: .whitespacesAndNewlines), !narrative.isEmpty {
            return narrative
        }
        return [askText, answerText]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

struct UnifiedPopup: View {
    let viewModel: OverlayViewModel
    let surface: UnifiedBarSurface
    let alert: AlertOverlayHostRouter.Alert
    var isFused: Bool = false
    var frozenRecapEntry: UnifiedRecapState.Entry?
    @State var copied = false

    var recap: UnifiedRecapState { viewModel.unified.recap }
    var primaryTextColor: Color { SemanticTokens.textPrimarySpec.color(isDark: surface.dark) }
    var secondaryTextColor: Color { SemanticTokens.textSecondarySpec.color(isDark: surface.dark) }
    var mutedTextColor: Color { SemanticTokens.textMutedSpec.color(isDark: surface.dark) }
    private var activeRecapEntry: UnifiedRecapState.Entry? { recap.visible ?? frozenRecapEntry }

    private var alertAccentColor: Color {
        switch alert {
        case .recap: SemanticTokens.accent
        case .disk: SemanticTokens.danger
        case .audit: SemanticTokens.warning
        }
    }

    var body: some View {
        let color = alertAccentColor
        VStack(alignment: .leading, spacing: 6) {
            if alert == .recap {
                if let entry = activeRecapEntry {
                    recapHeader(entry: entry)
                    recapBody(payload: entry.payload)
                    recapFooter(payload: entry.payload)
                }
            } else {
                warningContent(color: color)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .font(.system(size: 12))
        .buttonStyle(.plain)
        .foregroundStyle(primaryTextColor)
        .contentShape(Rectangle())
        .modifier(UnifiedPopupShellModifier(isFused: isFused, isDark: surface.dark, borderTint: color))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            surface.updateMeasuredPopupHeight(height)
        }
        .onHover { if alert == .recap { recap.hover($0) } }
        .onChange(of: alert) { _, next in
            if next != .recap { recap.hover(false) }
        }
        .onChange(of: recap.visible?.id) { _, nextID in
            copied = false
            if nextID != nil { surface.measuredPopupHeight = nil }
        }
        .onDisappear {
            if alert == .recap { recap.hover(false) }
        }
    }
}

private struct UnifiedPopupShellModifier: ViewModifier {
    let isFused: Bool
    let isDark: Bool
    let borderTint: Color

    @ViewBuilder
    func body(content: Content) -> some View {
        if isFused {
            content
        } else {
            content.compactUnifiedGlassCard(cornerRadius: 14, isDarkBackdrop: isDark, borderTint: borderTint)
        }
    }
}

/// 统一回顾右上角关闭按钮：倒计时启用时外圈绘制 17×17pt 迷你圆形倒计时进度环（融态与小胶囊独立浮卡共用）
struct UnifiedRecapCountdownCloseButton: View {
    private struct CountdownSnapshot {
        let id: UUID
        let total: Double
        let remaining: Double
    }

    let recap: UnifiedRecapState
    let isDark: Bool
    let iconColor: Color
    let onClose: () -> Void

    private var activeCountdown: CountdownSnapshot? {
        guard let entry = recap.visible,
              !entry.payload.isLoading,
              let total = recap.duration,
              total > 0,
              let remaining = recap.remaining else { return nil }
        return CountdownSnapshot(id: entry.id, total: total, remaining: remaining)
    }

    var body: some View {
        let countdown = activeCountdown
        let closeLabel = L10n.tr("关闭", en: "Close")
        Button(action: onClose) {
            ZStack {
                if let countdown {
                    RecapCountdownRing(
                        duration: countdown.total,
                        remaining: countdown.remaining,
                        paused: recap.paused,
                        isDark: isDark
                    )
                    .id("\(countdown.id.uuidString)-\(countdown.total)")
                }
                Image(systemName: "xmark")
                    .font(.system(size: countdown == nil ? 9.5 : 8, weight: .semibold))
                    .foregroundStyle(iconColor)
            }
            .frame(width: 17, height: 17)
            .contentShape(Circle())
        }
        .help(closeLabel)
        .accessibilityLabel(closeLabel)
    }
}

private struct RecapCountdownRing: View {
    let duration: Double
    let remaining: Double
    let paused: Bool
    let isDark: Bool
    @State private var progress: Double

    init(duration: Double, remaining: Double, paused: Bool, isDark: Bool) {
        self.duration = duration
        self.remaining = remaining
        self.paused = paused
        self.isDark = isDark
        _progress = State(initialValue: duration > 0 ? min(1, max(0, remaining / duration)) : 0)
    }

    var body: some View {
        let trackColor = isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
        ZStack {
            Circle().stroke(trackColor, lineWidth: 1.5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    SemanticTokens.accentSpec.color(isDark: isDark),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
        }
        .onChange(of: paused, initial: true) { _, stopped in
            if stopped {
                progress = duration > 0 ? min(1, max(0, remaining / duration)) : 0
            } else {
                withAnimation(.linear(duration: max(0, remaining))) { progress = 0 }
            }
        }
    }
}
