import Foundation
import SQLite3

extension DailyUsageTracker {
    /// 每天最多 1 次轻量扫描本机近 6 天活跃库（只读 `metadata`），固化昨日与周周期小时桶
    func scanLocalPastSixDaysIfNeeded(
        now: Date,
        todayKey: String,
        working: inout DailyUsageMemoryState
    ) {
        guard working.historyScannedDateKey != todayKey else { return }

        let todayStart = calendar.startOfDay(for: now)
        let sevenDaysStart = calendar.date(byAdding: .day, value: -6, to: todayStart)
            ?? todayStart.addingTimeInterval(-6 * 86400)
        let startSec = sevenDaysStart.timeIntervalSince1970
        let todayStartSec = todayStart.timeIntervalSince1970

        let candidates = listCandidateDatabases(modifiedSinceSec: startSec, limit: 120)
        let window = HistoryScanWindow(startSec: startSec, endSec: todayStartSec)
        var box = HistoryAccumulatorBox()

        for item in candidates {
            scanDatabasePastSteps(
                conversationId: item.conversationId,
                dbPath: item.dbPath,
                window: window,
                box: &box
            )
        }

        working.localPastDaysByDate = box.daysMap.mapValues { acc in
            DailyUsageDayBrief(
                dateKey: acc.dateKey,
                totalTokens: acc.inputTokens + acc.cachedTokens + acc.outputTokens,
                inputTokens: acc.inputTokens,
                cachedTokens: acc.cachedTokens,
                outputTokens: acc.outputTokens,
                thinkingTokens: acc.thinkingTokens,
                candidateTokens: acc.candidateTokens,
                stepCount: acc.stepCount,
                conversationCount: acc.conversations.count
            )
        }
        working.localPastEpochHours = box.epochHoursMap
        working.historyScannedDateKey = todayKey
    }

    /// 组装固定连续 7 天日柱（6 天前 -> 今日）与周期裁剪小时桶（自动整合本机与远端设备历史）
    func buildRecentSevenDaysAndEpochHours(
        state: DailyUsageMemoryState,
        mergedToday: DailyUsageSessionAccumulator,
        todayConvCount: Int,
        todayKey: String,
        now: Date
    ) -> (days: [DailyUsageDayBrief], epochHours: [DailyUsageEpochHourTotal]) {
        let todayStart = calendar.startOfDay(for: now)
        let dateKeys: [String] = (0..<7).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: todayStart) else { return nil }
            return DailyUsageSnapshot.dayKey(for: day, calendar: calendar)
        }

        let remotePastByDate = aggregateRemotePastDays(
            shards: state.syncPreferences.isEnabled ? state.allRemoteShards : [],
            todayKey: todayKey
        )

        let days = dateKeys.map { key -> DailyUsageDayBrief in
            if key == todayKey {
                let todayTotal = mergedToday.inputTokens + mergedToday.cachedTokens + mergedToday.outputTokens
                return DailyUsageDayBrief(
                    dateKey: key,
                    totalTokens: todayTotal,
                    inputTokens: mergedToday.inputTokens,
                    cachedTokens: mergedToday.cachedTokens,
                    outputTokens: mergedToday.outputTokens,
                    thinkingTokens: mergedToday.thinkingTokens,
                    candidateTokens: mergedToday.candidateTokens,
                    stepCount: mergedToday.stepCount,
                    conversationCount: todayConvCount
                )
            }
            return combineDayBrief(
                dateKey: key,
                local: state.localPastDaysByDate[key],
                remote: remotePastByDate[key]
            )
        }

        var combinedEpoch = state.localPastEpochHours
        for (epHour, item) in mergedToday.byEpochHour {
            var cur = combinedEpoch[epHour] ?? DailyUsageHourTotals()
            cur.totalTokens += item.totalTokens
            cur.netTokens += item.netTokens
            cur.stepCount += item.stepCount
            combinedEpoch[epHour] = cur
        }
        let epochList = combinedEpoch.map { epHour, item in
            DailyUsageEpochHourTotal(epochHour: epHour, totalTokens: item.totalTokens, netTokens: item.netTokens)
        }
        .sorted { $0.epochHour < $1.epochHour }

        return (days, epochList)
    }

    func buildLocalRecentSevenDaysForShard(
        working: DailyUsageMemoryState,
        localToday: DailyUsageDayBrief,
        now: Date
    ) -> [DailyUsageDayBrief] {
        let todayStart = calendar.startOfDay(for: now)
        let dateKeys: [String] = (0..<7).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: todayStart) else { return nil }
            return DailyUsageSnapshot.dayKey(for: day, calendar: calendar)
        }
        return dateKeys.map { key in
            if key == localToday.dateKey { return localToday }
            return working.localPastDaysByDate[key] ?? DailyUsageDayBrief(
                dateKey: key, totalTokens: 0, inputTokens: 0, cachedTokens: 0,
                outputTokens: 0, stepCount: 0, conversationCount: 0
            )
        }
    }
}

private extension DailyUsageTracker {
    struct HistoryDayAccumulator {
        let dateKey: String
        var inputTokens: Int = 0
        var cachedTokens: Int = 0
        var outputTokens: Int = 0
        var thinkingTokens: Int = 0
        var candidateTokens: Int = 0
        var stepCount: Int = 0
        var conversations: Set<String> = []
    }

    struct HistoryScanWindow {
        let startSec: Double
        let endSec: Double
    }

    struct HistoryAccumulatorBox {
        var daysMap: [String: HistoryDayAccumulator] = [:]
        var epochHoursMap: [Int: DailyUsageHourTotals] = [:]
    }

    func scanDatabasePastSteps(
        conversationId: String,
        dbPath: String,
        window: HistoryScanWindow,
        box: inout HistoryAccumulatorBox
    ) {
        autoreleasepool {
            guard let db = try? SQLiteDatabaseHelper.openReadOnly(at: dbPath) else { return }
            defer { sqlite3_close(db) }
            let sql = "SELECT metadata FROM steps WHERE step_type = 15 AND metadata IS NOT NULL"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
                  let validStmt = stmt else {
                return
            }
            defer { sqlite3_finalize(validStmt) }

            while sqlite3_step(validStmt) == SQLITE_ROW {
                let metadata = SQLiteDatabaseHelper.readBlobColumn(validStmt, index: 0)
                guard let parsed = decodeHistoryStepUsage(
                    metadata: metadata,
                    startSec: window.startSec,
                    endSec: window.endSec
                ) else {
                    continue
                }
                var dayAcc = box.daysMap[parsed.dateKey] ?? HistoryDayAccumulator(dateKey: parsed.dateKey)
                dayAcc.inputTokens += parsed.inputTokens
                dayAcc.cachedTokens += parsed.cachedTokens
                dayAcc.outputTokens += parsed.outputTokens
                dayAcc.thinkingTokens += parsed.thinkingTokens
                dayAcc.candidateTokens += parsed.candidateTokens
                dayAcc.stepCount += 1
                dayAcc.conversations.insert(conversationId)
                box.daysMap[parsed.dateKey] = dayAcc

                var ep = box.epochHoursMap[parsed.epochHour] ?? DailyUsageHourTotals()
                ep.totalTokens += parsed.inputTokens + parsed.cachedTokens + parsed.outputTokens
                ep.netTokens += parsed.inputTokens + parsed.outputTokens
                ep.stepCount += 1
                box.epochHoursMap[parsed.epochHour] = ep
            }
        }
    }

    struct HistoryStepUsage {
        let dateKey: String
        let epochHour: Int
        let inputTokens: Int
        let cachedTokens: Int
        let outputTokens: Int
        let thinkingTokens: Int
        let candidateTokens: Int
    }

    func decodeHistoryStepUsage(metadata: Data?, startSec: Double, endSec: Double) -> HistoryStepUsage? {
        guard let metadata, !metadata.isEmpty else { return nil }
        let meta = ProtobufWireDecoder.decode(metadata)
        guard let usage = meta.getSubmessage(9) else { return nil }
        let startTime = ProtobufWireDecoder.parseTimestamp(from: meta.getData(1))
        let endTime = ProtobufWireDecoder.parseTimestamp(from: meta.getData(7))
        let eventSec = startTime > 0 ? startTime : endTime
        guard eventSec >= startSec, eventSec < endSec else { return nil }

        let date = Date(timeIntervalSince1970: eventSec)
        return HistoryStepUsage(
            dateKey: DailyUsageSnapshot.dayKey(for: date, calendar: calendar),
            epochHour: Int(floor(eventSec / 3600.0)),
            inputTokens: max(0, usage.getVarint(2)),
            cachedTokens: max(0, usage.getVarint(5)),
            outputTokens: max(0, usage.getVarint(3)),
            thinkingTokens: max(0, usage.getVarint(9)),
            candidateTokens: max(0, usage.getVarint(10))
        )
    }

    func aggregateRemotePastDays(
        shards: [DailyUsageDeviceShard],
        todayKey: String
    ) -> [String: DailyUsageDayBrief] {
        var result: [String: DailyUsageDayBrief] = [:]
        for shard in shards {
            for brief in shard.recentDays where brief.dateKey < todayKey && brief.hasData {
                result[brief.dateKey] = combineDayBrief(dateKey: brief.dateKey, local: result[brief.dateKey], remote: brief)
            }
        }
        return result
    }

    func combineDayBrief(
        dateKey: String,
        local: DailyUsageDayBrief?,
        remote: DailyUsageDayBrief?
    ) -> DailyUsageDayBrief {
        let a = local
        let b = remote
        return DailyUsageDayBrief(
            dateKey: dateKey,
            totalTokens: (a?.totalTokens ?? 0) + (b?.totalTokens ?? 0),
            inputTokens: (a?.inputTokens ?? 0) + (b?.inputTokens ?? 0),
            cachedTokens: (a?.cachedTokens ?? 0) + (b?.cachedTokens ?? 0),
            outputTokens: (a?.outputTokens ?? 0) + (b?.outputTokens ?? 0),
            thinkingTokens: (a?.thinkingTokens ?? 0) + (b?.thinkingTokens ?? 0),
            candidateTokens: (a?.candidateTokens ?? 0) + (b?.candidateTokens ?? 0),
            stepCount: (a?.stepCount ?? 0) + (b?.stepCount ?? 0),
            conversationCount: (a?.conversationCount ?? 0) + (b?.conversationCount ?? 0)
        )
    }
}
