import Foundation

/// CodexDailyUsageTracker 的 7 天周配额历史回溯与动态缓存保鲜采样扩展
extension CodexDailyUsageTracker {
    func recordCacheObservationIfApplicable(
        parsed: ParsedUsageLine,
        stepSec: Double,
        contextTokens: Int,
        into entry: inout CachedRolloutUsage
    ) {
        if let prevSec = entry.lastStepSec,
           prevSec > 0,
           stepSec > prevSec,
           entry.lastStepContextTokens >= CacheTTLEstimator.minContextTokens {
            let gap = stepSec - prevSec
            if gap >= CacheTTLEstimator.minGapSec && gap <= CacheTTLEstimator.maxGapSec {
                let promptDenom = parsed.nonCachedInput + parsed.cached
                let hitRatio = promptDenom > 0 ? Double(parsed.cached) / Double(promptDenom) : 0
                let isExpired = hitRatio < CacheTTLEstimator.expiredHitRatioThreshold
                let modelId = max(1, modelCatalog.stableModelId(forSlug: parsed.modelSlug))
                entry.cacheTTLObservationsByModel[modelId, default: []].append(
                    CacheTTLObservation(observedAtSec: stepSec, gapSec: gap, isExpired: isExpired)
                )
            }
        }
        entry.lastStepSec = stepSec
        entry.lastStepContextTokens = contextTokens
    }

    func ingestRateLimitLine(_ data: Data, window: ScanWindowContext, into entry: inout CachedRolloutUsage) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tsStr = obj["timestamp"] as? String,
              let date = TelemetryCopyFormatter.parseISO8601Date(tsStr),
              let payload = obj["payload"] as? [String: Any],
              let rateLimits = payload["rate_limits"] as? [String: Any] else {
            return
        }
        let dayKey = DailyUsageSnapshot.dayKey(for: date, calendar: window.calendar)
        guard window.validDaySet.contains(dayKey) else { return }
        let buckets = CodexRolloutParser.parseRateLimitBuckets(from: rateLimits)
        guard let weekly = buckets.first(where: {
            let w = $0.window.lowercased()
            return w == "weekly" || w == "week"
        }) else {
            return
        }
        entry.weeklyQuotaSamples.append(
            QuotaSample(
                timestampSec: date.timeIntervalSince1970,
                dayKey: dayKey,
                remainingPct: max(0.0, min(100.0, weekly.exactRemainingPct)),
                resetISO: weekly.resetTime
            )
        )
    }

    func buildWeeklyQuotaHistory(
        from entries: [CachedRolloutUsage],
        window: ScanWindowContext
    ) -> [String: [DailyQuotaHistoryEntry]] {
        let samples = entries.flatMap(\.weeklyQuotaSamples).sorted { $0.timestampSec < $1.timestampSec }
        guard !samples.isEmpty else { return [:] }
        var dayStates: [String: WeeklyQuotaDayState] = [:]
        var prevSample: QuotaSample?
        for sample in samples {
            var state = dayStates[sample.dayKey] ?? WeeklyQuotaDayState()
            if let prev = prevSample, isNewResetWindow(previous: prev.resetISO, current: sample.resetISO) {
                state.didReset = true
                state.droppedBeforeResetPct = state.droppedTotalPct
                state.droppedAfterResetPct = 0
            } else if let prev = prevSample, sample.remainingPct < prev.remainingPct - 0.001 {
                let delta = prev.remainingPct - sample.remainingPct
                state.droppedTotalPct = ProtobufWireDecoder.roundTo2(state.droppedTotalPct + delta)
                if state.didReset {
                    state.droppedAfterResetPct = ProtobufWireDecoder.roundTo2(state.droppedAfterResetPct + delta)
                }
            }
            state.lastRemainingPct = sample.remainingPct
            if let reset = sample.resetISO { state.cycleResetISO = reset }
            dayStates[sample.dayKey] = state
            prevSample = sample
        }
        let historyEntries = window.recentDayKeys.compactMap { key -> DailyQuotaHistoryEntry? in
            guard let state = dayStates[key] else { return nil }
            return DailyQuotaHistoryEntry(
                dateKey: key,
                groupKey: "codex",
                droppedWeeklyPct: ProtobufWireDecoder.roundTo1(state.droppedTotalPct),
                droppedBeforeResetPct: ProtobufWireDecoder.roundTo1(state.droppedBeforeResetPct),
                droppedAfterResetPct: ProtobufWireDecoder.roundTo1(state.droppedAfterResetPct),
                didReset: state.didReset,
                cycleResetISO: state.cycleResetISO,
                endRemainingPct: state.lastRemainingPct.map { ProtobufWireDecoder.roundTo1($0) }
            )
        }
        return historyEntries.isEmpty ? [:] : ["codex": historyEntries]
    }

    func syncTodayQuotaDropFromHistoryIfNeeded(
        history: [DailyQuotaHistoryEntry],
        todayKey: String,
        into quotaDropByGroup: inout [String: DailyQuotaDropRecord]
    ) {
        guard let todayEntry = history.first(where: { $0.dateKey == todayKey }) else { return }
        let existing = quotaDropByGroup["codex"]
        if existing == nil || (existing?.droppedWeeklyPct ?? 0) < todayEntry.droppedWeeklyPct {
            var rec = existing ?? DailyQuotaDropRecord(groupKey: "codex")
            rec.droppedWeeklyPct = max(rec.droppedWeeklyPct, todayEntry.droppedWeeklyPct)
            if todayEntry.didReset && rec.weeklyResetCountToday == 0 {
                rec.weeklyResetCountToday = 1
                rec.droppedWeeklyBeforeResetPct = todayEntry.droppedBeforeResetPct
                rec.droppedWeeklyAfterResetPct = todayEntry.droppedAfterResetPct
            }
            if let endPct = todayEntry.endRemainingPct, rec.lastRemainingWeeklyPct == nil {
                rec.lastRemainingWeeklyPct = endPct
            }
            if let reset = todayEntry.cycleResetISO, rec.lastResetWeekly == nil {
                rec.lastResetWeekly = reset
            }
            quotaDropByGroup["codex"] = rec
        }
    }
}
