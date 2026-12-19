import CoreGraphics
import Foundation

/// 将实时遥测快照转换为一体式抽屉纯逻辑模型
public enum ComposerStatusBarDrawerEvaluator {
    public static func evaluate(
        snapshot: TelemetrySnapshot,
        preferences: DropletDisplayPreferences,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared,
        now: Date = Date()
    ) -> ComposerStatusBarDrawerModel {
        let stats = snapshot.stats
        let miniDisplay = MiniDotRingEvaluator.evaluate(stats: stats, preferences: preferences, metricsPolicy: metricsPolicy)
        let activeModel = TelemetryCopyFormatter.resolvedDisplayModel(
            stats: stats, fallbackModelLabel: snapshot.preselectedModelLabel, emptyPlaceholder: "-"
        )
        let matched = metricsPolicy.matchQuotaPair(forModelName: activeModel, quotas: snapshot.quotas)
        let contextModel = buildContext(
            stats: stats, miniDisplay: miniDisplay, modelName: activeModel,
            isSessionLoading: snapshot.loadingState.isSessionLoading, metricsPolicy: metricsPolicy
        )
        let dailyDrop = snapshot.dailyUsage.quotaDrop(
            forGroupPrefix: matched.groupPrefix, groupKeyResolver: metricsPolicy.normalizedQuotaGroupKey(from:)
        )
        let dropCopy = Self.formatWeeklyDailyDropCopy(record: dailyDrop)
        let weeklyTrailingNote: String? = (matched.bucket5h == nil && matched.bucketWeekly != nil)
            ? L10n.tr("无 5h 限制", en: "No 5h limit")
            : nil
        let isQuotaLoading = snapshot.loadingState.isQuotaLoading
        let weeklyFootnotes = QuotaColumnFootnotes(
            dailyDropText: dropCopy.columnText, trailingNoteText: weeklyTrailingNote, isLoading: isQuotaLoading
        )
        let baseWeekly = buildQuotaColumn(
            title: L10n.tr("周用量", en: "Weekly"), bucket: matched.bucketWeekly,
            showDecimals: preferences.showQuotaDecimals, footnotes: weeklyFootnotes, now: now
        )
        let q5hFootnotes = QuotaColumnFootnotes(dailyDropText: nil, trailingNoteText: nil, isLoading: isQuotaLoading)
        return ComposerStatusBarDrawerModel(
            header: buildHeader(snapshot: snapshot, activeModel: activeModel),
            context: contextModel,
            quota5h: buildQuotaColumn(
                title: L10n.tr("5h 额度", en: "5h Quota"), bucket: matched.bucket5h,
                showDecimals: preferences.showQuotaDecimals, footnotes: q5hFootnotes, now: now
            ),
            quotaWeekly: Self.attachWeeklyCycle(
                to: baseWeekly, bucket: matched.bucketWeekly, groupPrefix: matched.groupPrefix,
                dailyUsage: snapshot.dailyUsage, metricsPolicy: metricsPolicy, now: now
            ),
            speed: buildSpeedColumn(stats: stats),
            session: Self.buildSessionColumn(snapshot: snapshot, groupPrefix: matched.groupPrefix, metricsPolicy: metricsPolicy),
            today: Self.buildTodayColumn(
                snapshot: snapshot, groupPrefix: matched.groupPrefix,
                weeklyResetISO: matched.bucketWeekly?.resetTime, weeklyDropCopy: dropCopy, metricsPolicy: metricsPolicy, now: now
            ),
            contextDiagnostics: buildContextDiagnostics(
                trendSteps: stats.trendSteps, capTokens: miniDisplay.contextCapTokens,
                autoCompactLineTokens: contextModel.autoCompactLineTokens
            )
        )
    }

    private static func buildHeader(
        snapshot: TelemetrySnapshot,
        activeModel: String
    ) -> ComposerStatusBarDrawerHeader {
        let rawTitle = snapshot.conversationTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty ? L10n.tr("当前会话", en: "Current Session") : rawTitle
        let activityTitle = snapshot.stats.liveActivity.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLoadingEmptySession = snapshot.loadingState.isSessionLoading && snapshot.stats.totalSteps == 0
        let resolvedActivity: String
        if isLoadingEmptySession {
            resolvedActivity = L10n.tr("正在加载会话…", en: "Loading session…")
        } else if !activityTitle.isEmpty {
            resolvedActivity = activityTitle
        } else if snapshot.stats.totalSteps > 0 {
            resolvedActivity = LiveActivity.idleWaiting.title
        } else {
            resolvedActivity = LiveActivity.waitingForData.title
        }

        return ComposerStatusBarDrawerHeader(
            activityState: snapshot.stats.liveActivity.state,
            conversationTitle: title,
            modelLabel: activeModel,
            liveActivityTitle: resolvedActivity
        )
    }

    private static func buildContext(
        stats: ConversationStatsSnapshot,
        miniDisplay: MiniDotRingDisplay,
        modelName: String,
        isSessionLoading: Bool,
        metricsPolicy: any HostMetricsPolicy
    ) -> ComposerStatusBarDrawerContext {
        let capTokens = max(1, miniDisplay.contextCapTokens)
        let latestStep = (stats.trendSteps + stats.steps).max(by: { $0.idx < $1.idx })
        let hasSteps = stats.totalSteps > 0
        let cachedTokens = hasSteps ? max(0, latestStep?.cachedTokens ?? 0) : 0
        let inputTokens = hasSteps ? max(0, latestStep?.inputTokens ?? 0) : 0
        let usedTokens = hasSteps ? max(0, latestStep?.contextTokens ?? stats.summary.latestContextTokens) : 0
        let autoCompactLineTokens = metricsPolicy.autoCompactTokens(
            for: stats,
            modelName: modelName,
            capTokens: capTokens
        )
        let remainingToCompact = max(0, autoCompactLineTokens - usedTokens)
        let exceededCompact = max(0, usedTokens - autoCompactLineTokens)
        let remainingTokens = max(0, capTokens - usedTokens)
        let cachedRatio = min(1.0, Double(cachedTokens) / Double(capTokens))
        let inputRatio = min(max(0.0, 1.0 - cachedRatio), Double(inputTokens) / Double(capTokens))
        let usagePercent = hasSteps ? Int((miniDisplay.contextRatio * 100.0).rounded()) : 0
        let compositionSegments: [ComposerStatusBarDrawerContextSegment]
        if hasSteps, usedTokens > 0, let composition = stats.contextComposition {
            compositionSegments = ContextCompositionParser.buildNormalizedSegments(
                from: composition,
                usedTokens: usedTokens,
                capTokens: capTokens
            )
        } else {
            compositionSegments = []
        }

        return ComposerStatusBarDrawerContext(
            hasSteps: hasSteps,
            isLoading: isSessionLoading && !hasSteps,
            usagePercent: usagePercent,
            severity: miniDisplay.severity,
            usedTokens: usedTokens,
            capTokens: capTokens,
            autoCompactLineTokens: autoCompactLineTokens,
            remainingToCompactTokens: remainingToCompact,
            exceededCompactTokens: exceededCompact,
            cachedTokens: cachedTokens,
            inputTokens: inputTokens,
            remainingTokens: remainingTokens,
            cachedRatio: cachedRatio,
            inputRatio: inputRatio,
            compactCount: max(0, stats.summary.compactCount),
            lastCompactDurationSec: stats.summary.lastCompactDurationSec,
            compositionSegments: compositionSegments
        )
    }

    private struct QuotaColumnFootnotes {
        let dailyDropText: String?
        let trailingNoteText: String?
        let isLoading: Bool

        static let empty = QuotaColumnFootnotes(dailyDropText: nil, trailingNoteText: nil, isLoading: false)
    }

    private static func buildQuotaColumn(
        title: String,
        bucket: QuotaBucket?,
        showDecimals: Bool,
        footnotes: QuotaColumnFootnotes = .empty,
        now: Date
    ) -> ComposerStatusBarDrawerQuotaColumn {
        guard let bucket else {
            return ComposerStatusBarDrawerQuotaColumn(
                title: title,
                hasData: false,
                isLoading: footnotes.isLoading,
                remainingPct: 0,
                percentText: footnotes.isLoading ? "…" : "-",
                resetCountdownText: footnotes.isLoading ? L10n.tr("加载中…", en: "Loading…") : "-",
                tone: .neutral,
                dailyDropText: footnotes.dailyDropText,
                trailingNoteText: footnotes.trailingNoteText
            )
        }
        let clampedPct = max(0.0, min(100.0, bucket.remainingPct))
        let pctText = TelemetryCopyFormatter.formatQuotaPercent(clampedPct, showDecimals: showDecimals)
        let countdown = TelemetryCopyFormatter.formatCompactQuotaCountdown(
            resetTimeISO: bucket.resetTime,
            now: now
        )
        let resetText: String
        if countdown.isEmpty {
            resetText = "-"
        } else if countdown == "0m" || countdown == L10n.tr("即将", en: "Soon") {
            resetText = L10n.tr("即将重置", en: "Resets soon")
        } else {
            resetText = L10n.tr("\(countdown) 后重置", en: "Resets in \(countdown)")
        }
        return ComposerStatusBarDrawerQuotaColumn(
            title: title,
            hasData: true,
            remainingPct: clampedPct,
            percentText: pctText,
            resetCountdownText: resetText,
            tone: ComposerStatusBarEvaluator.quotaTone(for: clampedPct),
            dailyDropText: footnotes.dailyDropText,
            trailingNoteText: footnotes.trailingNoteText
        )
    }

    private static func buildSpeedColumn(stats: ConversationStatsSnapshot) -> ComposerStatusBarDrawerSpeedColumn {
        let hasSteps = stats.totalSteps > 0
        let summary = stats.summary
        let primaryTps = summary.latestStreamTps > 0 ? summary.latestStreamTps : summary.avgStreamTps
        let primaryTpsText = (hasSteps && primaryTps > 0) ? String(format: "%.1f", primaryTps) : "-"
        let sparkValues = Array(stats.trendSteps.suffix(6).map { max(0.0, $0.displayTps) })
        let cacheEval = CacheHitEvaluator.evaluate(stats: stats)
        let cacheHitText = resolveCacheHitText(hasSteps: hasSteps, cacheEval: cacheEval)
        let cacheTone = resolveCacheTone(cacheEval.tone)
        let ttftText = (hasSteps && summary.latestTtftSec > 0)
            ? String(format: "%.1fs", summary.latestTtftSec)
            : "-"

        return ComposerStatusBarDrawerSpeedColumn(
            hasSteps: hasSteps,
            primaryTps: primaryTps,
            avgTps: summary.avgStreamTps,
            primaryTpsText: primaryTpsText,
            recentSparkValues: sparkValues,
            cacheHitText: cacheHitText,
            cacheHitTone: cacheTone,
            ttftText: ttftText
        )
    }

    private static func resolveCacheHitText(hasSteps: Bool, cacheEval: CacheHitDisplayModel) -> String {
        guard hasSteps else { return "-" }
        if cacheEval.showsPercentSymbol, let rate = cacheEval.primaryRate {
            return "\(Int(rate.rounded()))%"
        }
        return cacheEval.primaryText
    }

    private static func resolveCacheTone(_ tone: CacheHitTone) -> ComposerStatusBarTone {
        switch tone {
        case .neutral: return .neutral
        case .healthy: return .healthy
        case .warning: return .warning
        case .critical: return .critical
        }
    }
}

private extension ComposerStatusBarDrawerEvaluator {
    /// 仅基于有效 contextTokens 趋势步计算上下文爬坡轨迹、压缩断崖与单步净增 Top 4（< 2 步返回 nil）
    static func buildContextDiagnostics(
        trendSteps: [StepMetrics],
        capTokens: Int,
        autoCompactLineTokens: Int
    ) -> ComposerStatusBarDrawerDiagnostics? {
        let validSteps = trendSteps.filter { $0.contextTokens > 0 }
        guard validSteps.count >= 2, let first = validSteps.first, let last = validSteps.last else {
            return nil
        }

        let safeCap = max(1, capTokens)
        let maxStepTokens = validSteps.map(\.contextTokens).max() ?? safeCap
        let thresholdHeadroomTokens = Int((Double(autoCompactLineTokens) * 1.20).rounded())
        let scaleMaxTokens = max(safeCap, maxStepTokens, thresholdHeadroomTokens)
        let autoCompactYRatio = min(1.0, max(0.0, Double(autoCompactLineTokens) / Double(scaleMaxTokens)))

        let analysis = analyzeTrajectorySteps(validSteps: validSteps, scaleMaxTokens: scaleMaxTokens)
        let topDeltas = buildTopDeltas(from: analysis.rawDeltas)

        return ComposerStatusBarDrawerDiagnostics(
            points: analysis.points,
            scaleMaxTokens: scaleMaxTokens,
            autoCompactLineTokens: autoCompactLineTokens,
            autoCompactLineYRatio: autoCompactYRatio,
            startStepIdx: first.idx,
            endStepIdx: last.idx,
            startTokens: first.contextTokens,
            endTokens: last.contextTokens,
            latestCompactionDrop: analysis.latestDrop,
            topDeltas: topDeltas
        )
    }

    private struct TrajectoryAnalysisResult {
        let points: [ComposerStatusBarDrawerTrajectoryPoint]
        let rawDeltas: [(step: StepMetrics, delta: Int)]
        let latestDrop: ComposerStatusBarDrawerTrajectoryPoint?
    }

    private static func analyzeTrajectorySteps(
        validSteps: [StepMetrics],
        scaleMaxTokens: Int
    ) -> TrajectoryAnalysisResult {
        var points: [ComposerStatusBarDrawerTrajectoryPoint] = []
        var rawDeltas: [(step: StepMetrics, delta: Int)] = []
        var latestDrop: ComposerStatusBarDrawerTrajectoryPoint?

        for (index, step) in validSteps.enumerated() {
            var isDrop = false
            var dropMagnitude = 0
            if index > 0 {
                let delta = step.contextTokens - validSteps[index - 1].contextTokens
                if delta <= ComposerStatusBarDrawerDiagnostics.compactionDropThreshold {
                    isDrop = true
                    dropMagnitude = abs(delta)
                } else if delta > 0 {
                    rawDeltas.append((step: step, delta: delta))
                }
            }
            let ratio = min(1.0, max(0.0, Double(step.contextTokens) / Double(scaleMaxTokens)))
            let point = ComposerStatusBarDrawerTrajectoryPoint(
                stepIdx: step.idx,
                contextTokens: step.contextTokens,
                ratioToScaleMax: ratio,
                isCompactionDrop: isDrop,
                dropTokens: dropMagnitude
            )
            points.append(point)
            if isDrop { latestDrop = point }
        }
        return TrajectoryAnalysisResult(points: points, rawDeltas: rawDeltas, latestDrop: latestDrop)
    }

    private static func buildTopDeltas(
        from rawDeltas: [(step: StepMetrics, delta: Int)]
    ) -> [ComposerStatusBarDrawerStepDelta] {
        let sortedTop = rawDeltas
            .sorted { lhs, rhs in
                lhs.delta != rhs.delta ? lhs.delta > rhs.delta : lhs.step.idx > rhs.step.idx
            }
            .prefix(4)
        let maxDelta = max(1, sortedTop.first?.delta ?? 1)
        return sortedTop.map { entry in
            let primaryAction = entry.step.actions.first
            let badge = primaryAction?.badge.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let text = primaryAction?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let detail = primaryAction?.detail.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resolvedText = text.isEmpty ? entry.step.modelLabel : text
            return ComposerStatusBarDrawerStepDelta(
                stepIdx: entry.step.idx,
                actionKind: primaryAction?.kind ?? .tool,
                actionBadge: badge.isEmpty ? L10n.tr("推理", en: "Step") : badge,
                actionText: resolvedText,
                actionDetail: detail.isEmpty ? resolvedText : detail,
                deltaTokens: entry.delta,
                ratioToMaxDelta: min(1.0, max(0.08, Double(entry.delta) / Double(maxDelta))),
                formattedDelta: "+\(TelemetryCopyFormatter.formatCompactTokens(entry.delta))"
            )
        }
    }
}
