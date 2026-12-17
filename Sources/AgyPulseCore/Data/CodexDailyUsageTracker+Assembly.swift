import Foundation

/// CodexDailyUsageTracker 的增量行扫描与 DailyUsageSnapshot 聚合扩展
extension CodexDailyUsageTracker {
    func scanRolloutIncremental(
        path: String,
        fileSize: UInt64,
        window: ScanWindowContext,
        into entry: inout CachedRolloutUsage
    ) {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: entry.nextByteOffset)
        } catch {
            return
        }

        var carry = Data()
        var consumedOffset = entry.nextByteOffset
        while consumedOffset < fileSize {
            var reachedEOF = false
            autoreleasepool {
                guard let chunk = try? handle.read(upToCount: Self.readChunkSize), !chunk.isEmpty else {
                    reachedEOF = true
                    return
                }
                var buffer = carry.isEmpty ? chunk : (carry + chunk)
                carry.removeAll(keepingCapacity: true)
                var lineStart = buffer.startIndex
                while let nlIndex = buffer[lineStart...].firstIndex(of: 0x0A) {
                    let slice = buffer[lineStart ..< nlIndex]
                    consumedOffset += UInt64(buffer.distance(from: lineStart, to: nlIndex) + 1)
                    if slice.range(of: Self.tokenUsageMarker) != nil {
                        ingestTokenUsageRecordLine(Data(slice), window: window, into: &entry)
                    } else if slice.range(of: Self.rateLimitsMarker) != nil {
                        ingestRateLimitLine(Data(slice), window: window, into: &entry)
                    }
                    lineStart = buffer.index(after: nlIndex)
                }
                if lineStart < buffer.endIndex {
                    carry = Data(buffer[lineStart...])
                }
                buffer.removeAll(keepingCapacity: false)
            }
            if reachedEOF { break }
        }
        entry.nextByteOffset = consumedOffset
    }

    func assembleSnapshotAndCacheProfile(
        entries: [CachedRolloutUsage],
        window: ScanWindowContext,
        quotaDropByGroup: [String: DailyQuotaDropRecord],
        nowSec: Double
    ) -> (DailyUsageSnapshot, CacheTTLProfileSnapshot) {
        let merged = mergeAccumulators(from: entries)
        let todayAcc = merged.dayTotals[window.todayKey] ?? DayAccumulator()
        let todayTotal = todayAcc.inputTokens + todayAcc.cachedTokens + todayAcc.outputTokens
        let recentDays = buildRecentDays(keys: window.recentDayKeys, merged: merged)
        let hourlyBuckets = buildHourlyBuckets(hourTotals: merged.hourTotals)
        let modelBreakdowns = buildModelBreakdowns(modelTotals: merged.modelTotals)
        let epochHours = merged.epochHourTotals.keys.sorted().map { eh in
            let acc = merged.epochHourTotals[eh]!
            return DailyUsageEpochHourTotal(epochHour: eh, totalTokens: acc.totalTokens, netTokens: acc.netTokens)
        }
        let historyByGroup = buildWeeklyQuotaHistory(from: entries, window: window)
        var effectiveDrops = quotaDropByGroup
        syncTodayQuotaDropFromHistoryIfNeeded(
            history: historyByGroup["codex"] ?? [],
            todayKey: window.todayKey,
            into: &effectiveDrops
        )
        let cacheProfile = CacheTTLEstimator.buildProfile(observationsByModel: merged.cacheTTLByModel, nowSec: nowSec)

        let snapshot = DailyUsageSnapshot(
            dateKey: window.todayKey,
            totalTokens: todayTotal,
            inputTokens: todayAcc.inputTokens,
            cachedTokens: todayAcc.cachedTokens,
            outputTokens: todayAcc.outputTokens,
            thinkingTokens: todayAcc.thinkingTokens,
            candidateTokens: todayAcc.candidateTokens,
            stepCount: todayAcc.stepCount,
            conversationCount: merged.dayConvCounts[window.todayKey] ?? 0,
            modelBreakdowns: modelBreakdowns,
            hourlyBuckets: hourlyBuckets,
            quotaDropByGroup: effectiveDrops,
            deviceBreakdowns: [],
            burnRateProfile: .empty,
            recentDays: recentDays,
            recentEpochHours: epochHours,
            quotaHistoryByGroup: historyByGroup,
            updatedAtSec: nowSec
        )
        return (snapshot, cacheProfile)
    }
}

extension CodexDailyUsageTracker {
    struct MergedDailyTotals {
        var dayTotals: [String: DayAccumulator] = [:]
        var dayConvCounts: [String: Int] = [:]
        var hourTotals: [Int: HourlyAccumulator] = [:]
        var epochHourTotals: [Int: HourlyAccumulator] = [:]
        var modelTotals: [String: ModelAccumulator] = [:]
        var cacheTTLByModel: [Int: [CacheTTLObservation]] = [:]
    }

    struct ParsedUsageLine {
        let date: Date
        let dayKey: String
        let modelSlug: String
        let nonCachedInput: Int
        let cached: Int
        let output: Int
        let thinking: Int
        let candidate: Int
    }

    private func ingestTokenUsageRecordLine(
        _ data: Data,
        window: ScanWindowContext,
        into entry: inout CachedRolloutUsage
    ) {
        guard let parsed = parseUsageLine(data, window: window) else { return }
        let total = parsed.nonCachedInput + parsed.cached + parsed.output
        let net = parsed.nonCachedInput + parsed.output
        let stepSec = parsed.date.timeIntervalSince1970
        let contextTokens = parsed.nonCachedInput + parsed.cached
        recordCacheObservationIfApplicable(parsed: parsed, stepSec: stepSec, contextTokens: contextTokens, into: &entry)

        var dayAcc = entry.byDay[parsed.dayKey] ?? DayAccumulator()
        dayAcc.inputTokens += parsed.nonCachedInput
        dayAcc.cachedTokens += parsed.cached
        dayAcc.outputTokens += parsed.output
        dayAcc.thinkingTokens += parsed.thinking
        dayAcc.candidateTokens += parsed.candidate
        dayAcc.stepCount += 1
        entry.byDay[parsed.dayKey] = dayAcc

        let epochHour = Int(floor(parsed.date.timeIntervalSince1970 / 3600.0))
        if epochHour >= window.cutoffEpochHour {
            var ehAcc = entry.byEpochHour[epochHour] ?? HourlyAccumulator()
            ehAcc.totalTokens += total
            ehAcc.netTokens += net
            ehAcc.stepCount += 1
            entry.byEpochHour[epochHour] = ehAcc
        }

        guard parsed.dayKey == window.todayKey else { return }
        let hour = window.calendar.component(.hour, from: parsed.date)
        var hAcc = entry.todayByHour[hour] ?? HourlyAccumulator()
        hAcc.totalTokens += total
        hAcc.netTokens += net
        hAcc.stepCount += 1
        entry.todayByHour[hour] = hAcc

        let label = parsed.modelSlug.isEmpty ? "ChatGPT" : modelCatalog.displayName(forSlug: parsed.modelSlug)
        var mAcc = entry.todayByModel[label] ?? ModelAccumulator(label: label)
        mAcc.inputTokens += parsed.nonCachedInput
        mAcc.cachedTokens += parsed.cached
        mAcc.outputTokens += parsed.output
        mAcc.stepCount += 1
        entry.todayByModel[label] = mAcc
    }

    func parseUsageLine(_ data: Data, window: ScanWindowContext) -> ParsedUsageLine? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["type"] as? String) == "token_usage_record",
              let tsStr = obj["timestamp"] as? String,
              let date = TelemetryCopyFormatter.parseISO8601Date(tsStr),
              let payload = obj["payload"] as? [String: Any],
              let usage = payload["usage"] as? [String: Any] else {
            return nil
        }
        let dayKey = DailyUsageSnapshot.dayKey(for: date, calendar: window.calendar)
        guard window.validDaySet.contains(dayKey) else { return nil }

        let rawInput = max(0, (usage["input_tokens"] as? NSNumber)?.intValue ?? 0)
        let rawCached = max(0, (usage["cached_input_tokens"] as? NSNumber)?.intValue ?? 0)
        let rawOutput = max(0, (usage["output_tokens"] as? NSNumber)?.intValue ?? 0)
        let rawReasoning = max(0, (usage["reasoning_output_tokens"] as? NSNumber)?.intValue ?? 0)
        guard rawInput > 0 || rawOutput > 0 else { return nil }

        let cached = min(rawInput, rawCached)
        let thinking = min(rawOutput, rawReasoning)
        return ParsedUsageLine(
            date: date,
            dayKey: dayKey,
            modelSlug: (payload["model"] as? String) ?? "",
            nonCachedInput: max(0, rawInput - cached),
            cached: cached,
            output: rawOutput,
            thinking: thinking,
            candidate: max(0, rawOutput - thinking)
        )
    }

    func mergeAccumulators(from entries: [CachedRolloutUsage]) -> MergedDailyTotals {
        var result = MergedDailyTotals()
        for entry in entries {
            for (dayKey, acc) in entry.byDay where acc.stepCount > 0 {
                var merged = result.dayTotals[dayKey] ?? DayAccumulator()
                merged.inputTokens += acc.inputTokens
                merged.cachedTokens += acc.cachedTokens
                merged.outputTokens += acc.outputTokens
                merged.thinkingTokens += acc.thinkingTokens
                merged.candidateTokens += acc.candidateTokens
                merged.stepCount += acc.stepCount
                result.dayTotals[dayKey] = merged
                result.dayConvCounts[dayKey, default: 0] += 1
            }
            for (eh, acc) in entry.byEpochHour {
                var merged = result.epochHourTotals[eh] ?? HourlyAccumulator()
                merged.totalTokens += acc.totalTokens
                merged.netTokens += acc.netTokens
                merged.stepCount += acc.stepCount
                result.epochHourTotals[eh] = merged
            }
            for (hour, acc) in entry.todayByHour {
                var merged = result.hourTotals[hour] ?? HourlyAccumulator()
                merged.totalTokens += acc.totalTokens
                merged.netTokens += acc.netTokens
                merged.stepCount += acc.stepCount
                result.hourTotals[hour] = merged
            }
            for (label, acc) in entry.todayByModel {
                var merged = result.modelTotals[label] ?? ModelAccumulator(label: label)
                merged.inputTokens += acc.inputTokens
                merged.cachedTokens += acc.cachedTokens
                merged.outputTokens += acc.outputTokens
                merged.stepCount += acc.stepCount
                result.modelTotals[label] = merged
            }
            for (modelId, list) in entry.cacheTTLObservationsByModel {
                result.cacheTTLByModel[modelId, default: []].append(contentsOf: list)
            }
        }
        return result
    }
}

private extension CodexDailyUsageTracker {
    func buildRecentDays(keys: [String], merged: MergedDailyTotals) -> [DailyUsageDayBrief] {
        keys.map { key in
            let acc = merged.dayTotals[key] ?? DayAccumulator()
            return DailyUsageDayBrief(
                dateKey: key,
                totalTokens: acc.inputTokens + acc.cachedTokens + acc.outputTokens,
                inputTokens: acc.inputTokens,
                cachedTokens: acc.cachedTokens,
                outputTokens: acc.outputTokens,
                thinkingTokens: acc.thinkingTokens,
                candidateTokens: acc.candidateTokens,
                stepCount: acc.stepCount,
                conversationCount: merged.dayConvCounts[key] ?? 0
            )
        }
    }

    func buildHourlyBuckets(hourTotals: [Int: HourlyAccumulator]) -> [DailyUsageHourlyBucket] {
        (0 ..< 24).map { hour in
            let acc = hourTotals[hour] ?? HourlyAccumulator()
            return DailyUsageHourlyBucket(
                hour: hour,
                totalTokens: acc.totalTokens,
                netTokens: acc.netTokens,
                stepCount: acc.stepCount
            )
        }
    }

    func buildModelBreakdowns(modelTotals: [String: ModelAccumulator]) -> [DailyUsageModelBreakdown] {
        modelTotals.values
            .sorted { ($0.inputTokens + $0.cachedTokens + $0.outputTokens) > ($1.inputTokens + $1.cachedTokens + $1.outputTokens) }
            .enumerated()
            .map { idx, item in
                DailyUsageModelBreakdown(
                    modelId: idx + 1,
                    modelLabel: item.label,
                    totalTokens: item.inputTokens + item.cachedTokens + item.outputTokens,
                    inputTokens: item.inputTokens,
                    cachedTokens: item.cachedTokens,
                    outputTokens: item.outputTokens,
                    stepCount: item.stepCount
                )
            }
    }
}
