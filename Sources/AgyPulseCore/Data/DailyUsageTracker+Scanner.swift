import Foundation
import SQLite3

extension DailyUsageTracker {
    struct DayBounds {
        let startSec: Double
        let endSec: Double
    }

    struct CandidateDatabaseFile {
        let conversationId: String
        let dbPath: String
        let mtimeSec: Double
    }

    func dayBounds(for date: Date) -> DayBounds {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
        return DayBounds(startSec: start.timeIntervalSince1970, endSec: end.timeIntervalSince1970)
    }

    func listTodayCandidateDatabases(startOfDaySec: Double) -> [CandidateDatabaseFile] {
        listCandidateDatabases(modifiedSinceSec: startOfDaySec, limit: Self.maxScannedFiles)
    }

    func listCandidateDatabases(modifiedSinceSec: Double, limit: Int) -> [CandidateDatabaseFile] {
        let convDir = antigravityDir.appendingPathComponent("conversations", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: convDir.path) else {
            return []
        }
        let cutoffSec = modifiedSinceSec - 5.0
        let walFiles = Set(files.filter { $0.hasSuffix(".db-wal") })
        var candidates: [CandidateDatabaseFile] = []
        for fileName in files where fileName.hasSuffix(".db") {
            let convId = String(fileName.dropLast(3))
            guard ConversationSQLiteReader.isValidConversationId(convId) else { continue }
            let dbPath = convDir.appendingPathComponent(fileName, isDirectory: false).path
            let latestMtime = FastFileStat.latestDatabaseModification(path: dbPath, fileName: fileName, walFiles: walFiles)
            guard latestMtime > 0, latestMtime >= cutoffSec else { continue }
            candidates.append(CandidateDatabaseFile(conversationId: convId, dbPath: dbPath, mtimeSec: latestMtime))
        }
        candidates.sort { $0.mtimeSec > $1.mtimeSec }
        return Array(candidates.prefix(limit))
    }

    func scanSingleDatabaseIfChanged(
        dbPath: String,
        existingRecord: DailyUsageTrackedFileRecord?,
        dayBounds: DayBounds,
        nowSec: Double
    ) -> DailyUsageTrackedFileRecord? {
        guard let dbStamp = SQLiteDatabaseHelper.fileStamp(atPath: dbPath) else {
            return nil
        }
        let walStamp = SQLiteDatabaseHelper.fileStamp(atPath: "\(dbPath)-wal")
        let walMtimeNs = walStamp?.mtimeNs ?? 0
        let walSize = walStamp?.size ?? 0

        if let existing = existingRecord,
           existing.dbMtimeNs == dbStamp.mtimeNs,
           existing.dbSize == dbStamp.size,
           existing.walMtimeNs == walMtimeNs,
           existing.walSize == walSize {
            return nil
        }

        var committed = existingRecord?.committed ?? DailyUsageSessionAccumulator()
        var transient = DailyUsageSessionAccumulator()
        var lastCommittedIdx = existingRecord?.lastCommittedIdx ?? -1
        var encounteredNonTerminal = false

        autoreleasepool {
            guard let db = try? SQLiteDatabaseHelper.openReadOnly(at: dbPath) else { return }
            defer { sqlite3_close(db) }
            readStepUsageRows(db: db, afterIdx: lastCommittedIdx, dayBounds: dayBounds) { parsed in
                if !encounteredNonTerminal && parsed.isTerminal {
                    committed.appendStep(parsed)
                    lastCommittedIdx = parsed.idx
                } else {
                    encounteredNonTerminal = true
                    transient.appendStep(parsed)
                }
            }
        }

        return DailyUsageTrackedFileRecord(
            dbMtimeNs: dbStamp.mtimeNs,
            dbSize: dbStamp.size,
            walMtimeNs: walMtimeNs,
            walSize: walSize,
            lastCommittedIdx: lastCommittedIdx,
            lastTouchedSec: nowSec,
            committed: committed,
            transient: transient
        )
    }

    func pruneTrackedFiles(in state: inout DailyUsageMemoryState) {
        guard state.fileRecords.count > Self.maxTrackedFiles else { return }
        let sortedKeys = state.fileRecords
            .sorted { $0.value.lastTouchedSec > $1.value.lastTouchedSec }
            .prefix(Self.maxTrackedFiles)
            .map(\.key)
        let keep = Set(sortedKeys)
        state.fileRecords = state.fileRecords.filter { keep.contains($0.key) }
    }

    func buildSnapshot(
        from state: DailyUsageMemoryState,
        dateKey: String,
        updatedAtSec: Double
    ) -> DailyUsageSnapshot {
        let localConvs = localActiveConversationMap(from: state.fileRecords)
        let activeRemoteShards = state.syncPreferences.isEnabled ? state.remoteShards : []
        let mergeOutcome = DailyUsageSyncEngine.mergeConversations(
            local: localConvs,
            remoteShards: activeRemoteShards,
            localDeviceId: state.syncPreferences.deviceId,
            localDeviceName: state.syncPreferences.effectiveDeviceDisplayName
        )
        let total = mergeOutcome.merged
        let activeConversations = mergeOutcome.activeConversationCount

        let modelBreakdowns = makeModelBreakdowns(from: total)
        let hourlyBuckets = makeHourlyBuckets(from: total)

        let effectiveUpdatedAtSec = updatedAtSec > 0 ? updatedAtSec : nowProvider().timeIntervalSince1970
        let totalTokens = total.inputTokens + total.cachedTokens + total.outputTokens
        let sevenDaysAndEpoch = buildRecentSevenDaysAndEpochHours(
            state: state,
            mergedToday: total,
            todayConvCount: activeConversations,
            todayKey: dateKey,
            now: Date(timeIntervalSince1970: effectiveUpdatedAtSec)
        )
        let mergedQuotaHistory = mergeQuotaHistory(
            state: state,
            dateKey: dateKey,
            updatedAtSec: effectiveUpdatedAtSec
        )
        return DailyUsageSnapshot(
            dateKey: dateKey,
            totalTokens: totalTokens,
            inputTokens: total.inputTokens,
            cachedTokens: total.cachedTokens,
            outputTokens: total.outputTokens,
            thinkingTokens: total.thinkingTokens,
            candidateTokens: total.candidateTokens,
            stepCount: total.stepCount,
            conversationCount: activeConversations,
            modelBreakdowns: modelBreakdowns,
            hourlyBuckets: hourlyBuckets,
            quotaDropByGroup: state.quotaDropByGroup,
            deviceBreakdowns: mergeOutcome.deviceBreakdowns,
            burnRateProfile: state.burnRateProfile,
            recentDays: sevenDaysAndEpoch.days,
            recentEpochHours: sevenDaysAndEpoch.epochHours,
            quotaHistoryByGroup: mergedQuotaHistory,
            updatedAtSec: updatedAtSec
        )
    }

    private func mergeQuotaHistory(
        state: DailyUsageMemoryState,
        dateKey: String,
        updatedAtSec: Double
    ) -> [String: [DailyQuotaHistoryEntry]] {
        var merged = DailyUsageMemoryState.archivedQuotaHistory(
            merging: state.quotaDropByGroup,
            dateKey: dateKey,
            into: state.quotaHistoryByGroup,
            updatedAtSec: updatedAtSec
        )
        guard state.syncPreferences.isEnabled else { return merged }
        for shard in state.allRemoteShards where !shard.quotaHistoryByGroup.isEmpty {
            merged = DailyQuotaHistoryMerger.merge(local: merged, incoming: shard.quotaHistoryByGroup)
        }
        return merged
    }

    private func makeModelBreakdowns(from total: DailyUsageSessionAccumulator) -> [DailyUsageModelBreakdown] {
        total.byModel.map { modelId, item in
            DailyUsageModelBreakdown(
                modelId: modelId,
                modelLabel: modelId > 0 ? modelCatalog.label(for: modelId) : "-",
                totalTokens: item.totalTokens,
                inputTokens: item.inputTokens,
                cachedTokens: item.cachedTokens,
                outputTokens: item.outputTokens,
                stepCount: item.stepCount
            )
        }
        .sorted { lhs, rhs in
            lhs.totalTokens != rhs.totalTokens ? lhs.totalTokens > rhs.totalTokens : lhs.stepCount > rhs.stepCount
        }
    }

    private func makeHourlyBuckets(from total: DailyUsageSessionAccumulator) -> [DailyUsageHourlyBucket] {
        total.byHour.map { hour, item in
            DailyUsageHourlyBucket(
                hour: hour,
                totalTokens: item.totalTokens,
                netTokens: item.netTokens,
                stepCount: item.stepCount
            )
        }
        .sorted { $0.hour < $1.hour }
    }
}

// MARK: - SQLite 行解码与每日配额掉额账本

extension DailyUsageTracker {
    func applyQuotaSamples(
        _ quotas: [QuotaBucket],
        state: inout DailyUsageMemoryState,
        nowSec: Double
    ) -> Bool {
        let grouped = Dictionary(grouping: quotas) {
            DailyUsageSnapshot.normalizedQuotaGroupKey(from: "\($0.group) \($0.id)")
        }
        let merged = mergeAllActiveConversations(state: state)
        var changed = false

        for (groupKey, buckets) in grouped {
            var record = state.quotaDropByGroup[groupKey] ?? DailyQuotaDropRecord(groupKey: groupKey)
            let before = record
            if let b5h = buckets.first(where: { $0.window.lowercased() == "5h" }) {
                updateWindowDrop(
                    currPct: clampQuotaPct(b5h.exactRemainingPct),
                    currReset: b5h.resetTime,
                    lastPct: &record.lastRemaining5hPct,
                    lastReset: &record.lastReset5h,
                    accumulatedDrop: &record.dropped5hPct
                )
            }
            var weeklyOutcome: (deltaWeeklyPct: Double, didResetCycle: Bool) = (0, false)
            if let bWeek = buckets.first(where: { $0.window.lowercased().hasPrefix("week") }) {
                weeklyOutcome = updateWeeklyWindowDrop(
                    currPct: clampQuotaPct(bWeek.exactRemainingPct),
                    currReset: bWeek.resetTime,
                    record: &record,
                    nowSec: nowSec
                )
            }
            if record != before {
                state.quotaDropByGroup[groupKey] = record
                changed = true
            }
            let prevProfile = state.burnRateProfile
            recordBurnRateSampleIfNeeded(
                merged: merged,
                context: BurnRateSampleContext(
                    groupKey: groupKey,
                    deltaWeeklyPct: weeklyOutcome.deltaWeeklyPct,
                    didResetCycle: weeklyOutcome.didResetCycle,
                    record: record,
                    nowSec: nowSec
                ),
                state: &state
            )
            if state.burnRateProfile != prevProfile {
                changed = true
            }
        }
        return changed
    }

    private func updateWindowDrop(
        currPct: Double,
        currReset: String?,
        lastPct: inout Double?,
        lastReset: inout String?,
        accumulatedDrop: inout Double
    ) {
        guard let prevPct = lastPct else {
            lastPct = currPct
            lastReset = currReset
            return
        }
        let resetChanged = currReset != nil && lastReset != nil && currReset != lastReset
        let jumpedUp = currPct > prevPct + Self.resetJumpThresholdPct
        if jumpedUp || (resetChanged && currPct >= prevPct) {
            lastPct = currPct
            lastReset = currReset
            return
        }
        let delta = prevPct - currPct
        if delta >= Self.minDeltaPct {
            accumulatedDrop = ProtobufWireDecoder.roundTo2(accumulatedDrop + delta)
            lastPct = currPct
            lastReset = currReset
        } else if lastReset != currReset {
            lastReset = currReset
        }
    }

    private func clampQuotaPct(_ value: Double) -> Double {
        min(100.0, max(0.0, value))
    }

    private func readStepUsageRows(
        db: OpaquePointer,
        afterIdx: Int,
        dayBounds: DayBounds,
        handler: (DailyParsedStepUsage) -> Void
    ) {
        let sql = """
            SELECT idx, status, metadata FROM steps
            WHERE step_type = 15 AND idx > ? AND metadata IS NOT NULL
            ORDER BY idx ASC
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(afterIdx))

        while sqlite3_step(validStmt) == SQLITE_ROW {
            let idx = Int(sqlite3_column_int64(validStmt, 0))
            let status = Int(sqlite3_column_int64(validStmt, 1))
            let metadata = SQLiteDatabaseHelper.readBlobColumn(validStmt, index: 2)
            if let parsed = parseStepUsage(idx: idx, status: status, metadata: metadata, dayBounds: dayBounds) {
                handler(parsed)
            }
        }
    }

    private func parseStepUsage(
        idx: Int,
        status: Int,
        metadata: Data?,
        dayBounds: DayBounds
    ) -> DailyParsedStepUsage? {
        guard let metadata, !metadata.isEmpty else { return nil }
        let meta = ProtobufWireDecoder.decode(metadata)
        guard let usage = meta.getSubmessage(9) else { return nil }

        let startTime = ProtobufWireDecoder.parseTimestamp(from: meta.getData(1))
        let endTime = ProtobufWireDecoder.parseTimestamp(from: meta.getData(7))
        let eventSec = startTime > 0 ? startTime : endTime
        guard eventSec >= dayBounds.startSec, eventSec < dayBounds.endSec else {
            return nil
        }

        let usageModel = usage.getVarint(1)
        let modelId = usageModel != 0 ? usageModel : meta.getVarint(11)
        let hour = min(23, max(0, calendar.component(.hour, from: Date(timeIntervalSince1970: eventSec))))

        return DailyParsedStepUsage(
            idx: idx,
            isTerminal: StepRowParser.isTerminalStatus(status),
            modelId: modelId,
            hour: hour,
            epochHour: Int(floor(eventSec / 3600.0)),
            inputTokens: max(0, usage.getVarint(2)),
            cachedTokens: max(0, usage.getVarint(5)),
            outputTokens: max(0, usage.getVarint(3)),
            thinkingTokens: max(0, usage.getVarint(9)),
            candidateTokens: max(0, usage.getVarint(10))
        )
    }
}
