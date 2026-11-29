import AgyPulseCore
import SwiftUI

/// 最近 24 步速率液态光柱趋势图组件（固定 24 槽位等宽网格、悬停实时读数、通透玻璃蚀刻槽容器）
public struct SpeedTrendChartView: View, Equatable {
    private static let maxSlotCount = ConversationSQLiteReader.trendBarCount
    private static let chartHeight: CGFloat = 44
    private static let maxBarHeight: CGFloat = 40

    public let trendSteps: [StepMetrics]
    public let modelsUsed: [String]
    public let isOrchestrator: Bool
    public let isDarkBackdrop: Bool

    @State private var hoveredStepId: Int?

    nonisolated public static func == (lhs: SpeedTrendChartView, rhs: SpeedTrendChartView) -> Bool {
        lhs.trendSteps == rhs.trendSteps
            && lhs.modelsUsed == rhs.modelsUsed
            && lhs.isOrchestrator == rhs.isOrchestrator
            && lhs.isDarkBackdrop == rhs.isDarkBackdrop
    }

    public init(
        trendSteps: [StepMetrics],
        modelsUsed: [String] = [],
        isOrchestrator: Bool = false,
        isDarkBackdrop: Bool = false
    ) {
        self.trendSteps = trendSteps
        self.modelsUsed = modelsUsed
        self.isOrchestrator = isOrchestrator
        self.isDarkBackdrop = isDarkBackdrop
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.tr("速率趋势", en: "Speed Trend"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(SemanticTokens.textPrimary)

                Spacer(minLength: 6)

                trailingHeaderContent
            }

            if trendSteps.isEmpty {
                Text(L10n.tr("暂无速率趋势样本", en: "No speed samples yet"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .frame(maxWidth: .infinity, minHeight: Self.chartHeight, alignment: .center)
            } else {
                barsRow
            }
        }
        .padding(.horizontal, SemanticTokens.space12)
        .padding(.vertical, SemanticTokens.space10)
        .liquidGlassWell(cornerRadius: 16, isDarkBackdrop: isDarkBackdrop)
    }

    @ViewBuilder
    private var trailingHeaderContent: some View {
        if let hoveredId = hoveredStepId,
           let step = trendSteps.first(where: { $0.idx == hoveredId }) {
            let modelTag = TelemetryCopyFormatter.stepModelTag(step.modelLabel, in: modelsUsed)
            let captionColor = StepModelBadgeStyle.trendBarColor(
                for: step.orchestratorPhase,
                isDarkBackdrop: isDarkBackdrop
            )
            Text(String(format: "#%d · %.1f tok/s · %@", step.idx, step.displayTps, modelTag))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(captionColor)
                .lineLimit(1)
        } else if isOrchestrator {
            let legendItems = TelemetryCopyFormatter.trendOrchestratorLegend(
                from: trendSteps,
                allModelsUsed: modelsUsed
            )
            if !legendItems.isEmpty {
                HStack(spacing: 8) {
                    ForEach(legendItems) { item in
                        HStack(spacing: 3.5) {
                            Circle()
                                .fill(StepModelBadgeStyle.trendBarColor(for: item.phase, isDarkBackdrop: isDarkBackdrop))
                                .frame(width: 5.5, height: 5.5)
                            Text(item.label)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop))
                                .lineLimit(1)
                        }
                    }
                }
            } else {
                defaultTrailingCaption
            }
        } else {
            defaultTrailingCaption
        }
    }

    private var defaultTrailingCaption: some View {
        let text = trendSteps.count < Self.maxSlotCount
            ? L10n.tr(
                "已记录 \(trendSteps.count) 步 · 划过看详情",
                en: "\(trendSteps.count) steps · Hover for details"
            )
            : L10n.tr(
                "最近 \(Self.maxSlotCount) 步 · 划过看详情",
                en: "Last \(Self.maxSlotCount) steps · Hover for details"
            )
        return Text(text)
            .font(.system(size: 10, weight: .regular, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(SemanticTokens.textMuted)
            .lineLimit(1)
    }

    private var barsRow: some View {
        let visibleSteps = Array(trendSteps.suffix(Self.maxSlotCount))
        let maxTps = max(100.0, visibleSteps.map(\.displayTps).max() ?? 100.0)
        let lastId = visibleSteps.last?.idx
        let emptySlotCount = max(0, Self.maxSlotCount - visibleSteps.count)
        let baselineColor = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.10)
            : Color.black.opacity(0.08)

        return VStack(spacing: 2) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(visibleSteps) { step in
                    trendBar(step: step, maxTps: maxTps, isLatest: step.idx == lastId)
                }
                ForEach(0..<emptySlotCount, id: \.self) { _ in
                    emptySlotPlaceholder
                }
            }
            .frame(height: Self.chartHeight, alignment: .bottom)

            Rectangle()
                .fill(baselineColor)
                .frame(height: 0.5)
        }
    }

    private var emptySlotPlaceholder: some View {
        let placeholderFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.07)
            : Color.black.opacity(0.05)

        return ZStack(alignment: .bottom) {
            Color.clear
            Capsule(style: .continuous)
                .fill(placeholderFill)
                .frame(height: 2.5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    private func trendBar(step: StepMetrics, maxTps: Double, isLatest: Bool) -> some View {
        let ratio = max(0.10, min(1.0, step.displayTps / maxTps))
        let isHovered = hoveredStepId == step.idx
        let barColor = barBaseColor(step: step, isLatest: isLatest, isHovered: isHovered)

        return ZStack(alignment: .bottom) {
            Color.clear
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [barColor, barColor.opacity(0.62)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(height: CGFloat(ratio) * Self.maxBarHeight)
                .shadow(
                    color: (isLatest || isHovered)
                        ? barColor.opacity(isDarkBackdrop ? 0.30 : 0.42)
                        : .clear,
                    radius: isHovered ? 3.5 : 2.0,
                    x: 0,
                    y: 0
                )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(x: isHovered ? 1.14 : 1.0, y: 1.0, anchor: .bottom)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                if hovering {
                    hoveredStepId = step.idx
                } else if hoveredStepId == step.idx {
                    hoveredStepId = nil
                }
            }
        }
        .help(barTooltip(for: step))
    }

    private func barBaseColor(step: StepMetrics, isLatest: Bool, isHovered: Bool) -> Color {
        if step.isOneShot && !isHovered {
            return SemanticTokens.textMuted.opacity(isDarkBackdrop ? 0.45 : 0.38)
        }
        let roleColor = StepModelBadgeStyle.trendBarColor(
            for: step.orchestratorPhase,
            isDarkBackdrop: isDarkBackdrop
        )
        if isHovered || isLatest {
            return roleColor
        }
        return roleColor.opacity(0.76)
    }

    private func barTooltip(for step: StepMetrics) -> String {
        let oneShotFmt = L10n.tr("%.1f tok/s (单包)", en: "%.1f tok/s (1-shot)")
        let rateStr = step.streamTps.map { String(format: "%.1f tok/s", $0) }
            ?? String(format: oneShotFmt, step.e2eTps)
        let header = TelemetryCopyFormatter.stepModelTooltip(for: step)
        return L10n.tr("\(header)\n速率: \(rateStr)", en: "\(header)\nSpeed: \(rateStr)")
    }
}

/// 双列模型配额剩余进度条区块组件（玻璃蚀刻槽 + 发光胶囊进度条）
public struct QuotaSectionView: View, Equatable {
    public let quotas: [QuotaBucket]
    public let showQuotaDecimals: Bool
    public let isDarkBackdrop: Bool

    nonisolated public static func == (lhs: QuotaSectionView, rhs: QuotaSectionView) -> Bool {
        lhs.quotas == rhs.quotas
            && lhs.showQuotaDecimals == rhs.showQuotaDecimals
            && lhs.isDarkBackdrop == rhs.isDarkBackdrop
    }

    public init(quotas: [QuotaBucket], showQuotaDecimals: Bool = true, isDarkBackdrop: Bool = false) {
        self.quotas = quotas
        self.showQuotaDecimals = showQuotaDecimals
        self.isDarkBackdrop = isDarkBackdrop
    }

    private let columns = [
        GridItem(.flexible(), spacing: SemanticTokens.space12),
        GridItem(.flexible(), spacing: SemanticTokens.space12),
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: SemanticTokens.space8) {
            HStack {
                Text(L10n.tr("配额剩余 (Quota)", en: "Remaining Quota"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(SemanticTokens.textPrimary)

                Spacer()

                Text(L10n.tr("实时同步", en: "Live Sync"))
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(SemanticTokens.textMuted)
            }

            if quotas.isEmpty {
                Text(L10n.tr("正在同步本地配额状态…", en: "Syncing local quota status…"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LazyVGrid(columns: columns, spacing: SemanticTokens.space8) {
                    ForEach(quotas) { bucket in
                        quotaCell(bucket)
                    }
                }
            }
        }
        .padding(.horizontal, SemanticTokens.space12)
        .padding(.vertical, SemanticTokens.space10)
        .liquidGlassWell(cornerRadius: 16, isDarkBackdrop: isDarkBackdrop)
    }

    private func quotaCell(_ bucket: QuotaBucket) -> some View {
        let shortGroup = bucket.group.contains("Gemini") ? "Gemini" : "Claude/GPT"
        let barColor = quotaTintColor(for: bucket.remainingPct)
        let clampedFraction = max(0.0, min(1.0, bucket.remainingPct / 100.0))
        let trackFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.10)
            : Color.black.opacity(0.07)

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text("\(shortGroup) · \(bucket.window)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(SemanticTokens.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 2)

                Text(TelemetryCopyFormatter.formatQuotaPercent(bucket.remainingPct, showDecimals: showQuotaDecimals))
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(barColor)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(trackFill)
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [barColor.opacity(0.85), barColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: geo.size.width * clampedFraction)
                        .shadow(
                            color: barColor.opacity(isDarkBackdrop ? 0.24 : 0.32),
                            radius: 2.0,
                            x: 0,
                            y: 0
                        )
                }
            }
            .frame(height: 5)

            Text(TelemetryCopyFormatter.formatQuotaResetCountdown(resetTimeISO: bucket.resetTime))
                .font(.system(size: 9.5))
                .foregroundStyle(SemanticTokens.textMuted)
                .lineLimit(1)
        }
    }

    private func quotaTintColor(for remainingPct: Double) -> Color {
        remainingPct > 50 ? SemanticTokens.success : SemanticTokens.warning
    }
}

/// 复制反馈上浮轻提示胶囊（光学高透玻璃胶囊控件，如 `Toast · Copied`）
public struct CopiedToastView: View {
    public let message: String
    public let isDarkBackdrop: Bool

    public init(message: String, isDarkBackdrop: Bool = false) {
        self.message = message
        self.isDarkBackdrop = isDarkBackdrop
    }

    public var body: some View {
        HStack(spacing: SemanticTokens.space6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(SemanticTokens.success)

            Text(message)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(SemanticTokens.textPrimary)
        }
        .padding(.horizontal, SemanticTokens.space12)
        .padding(.vertical, 6)
        .liquidGlassCapsuleControl(
            isDarkBackdrop: isDarkBackdrop,
            tint: SemanticTokens.success
        )
    }
}

#if DEBUG
#Preview("速率趋势 · 单步 vs 满槽") {
    let sampleSteps = AgyPulsePreviewFixtures.makeSampleSteps()
    let singleStep = Array(sampleSteps.prefix(1))
    let manySteps = (0..<24).map { idx in
        AgyPulsePreviewFixtures.makeStep(
            idx: idx + 1,
            tps: 110 + Double((idx * 37) % 140),
            outputTokens: 600,
            contextTokens: 80_000,
            action: sampleSteps[idx % sampleSteps.count].actions[0]
        )
    }

    PreviewDualThemeStack(padding: 20) { isDark in
        VStack(spacing: 12) {
            SpeedTrendChartView(trendSteps: singleStep, isDarkBackdrop: isDark)
            SpeedTrendChartView(trendSteps: manySteps, isDarkBackdrop: isDark)
        }
        .frame(width: 352)
    }
}
#endif
