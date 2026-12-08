import Foundation
import SQLite3

extension CacheTTLProfileTracker {
    struct CandidateDatabaseFile {
        let conversationId: String
        let dbPath: String
        let mtimeSec: Double
    }

    struct SingleScanOutcome {
        let updatedRecord: CacheTTLTrackedFileRecord?
        let newObservations: [(modelId: Int, observation: CacheTTLObservation)]
    }

    func listCandidateDatabases(nowSec: Double) -> [CandidateDatabaseFile] {
        let convDir = antigravityDir.appendingPathComponent("conversations", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: convDir.path) else {
            return []
        }
        let cutoffSec = nowSec - Self.maxFileAgeSec
        var candidates: [CandidateDatabaseFile] = []
        for fileName in files where fileName.hasSuffix(".db") {
            let convId = String(fileName.dropLast(3))
            guard ConversationSQLiteReader.isValidConversationId(convId) else { continue }
            let dbPath = convDir.appendingPathComponent(fileName, isDirectory: false).path
            let dbMtime = FastFileStat.modificationSec(path: dbPath)
            let walMtime = FastFileStat.modificationSec(path: "\(dbPath)-wal")
            let latestMtime = max(dbMtime, walMtime)
            guard latestMtime > 0, latestMtime >= cutoffSec else { continue }
            candidates.append(CandidateDatabaseFile(conversationId: convId, dbPath: dbPath, mtimeSec: latestMtime))
        }
        candidates.sort { $0.mtimeSec > $1.mtimeSec }
        return Array(candidates.prefix(Self.maxScannedFiles))
    }

    func scanSingleDatabaseIfChanged(
        conversationId _: String,
        dbPath: String,
        existingRecord: CacheTTLTrackedFileRecord?,
        nowSec: Double
    ) -> SingleScanOutcome {
        guard let dbStamp = SQLiteDatabaseHelper.fileStamp(atPath: dbPath) else {
            return SingleScanOutcome(updatedRecord: nil, newObservations: [])
        }
        let walStamp = SQLiteDatabaseHelper.fileStamp(atPath: "\(dbPath)-wal")
        let walMtimeNs = walStamp?.mtimeNs ?? 0
        let walSize = walStamp?.size ?? 0

        if let existing = existingRecord,
           existing.dbMtimeNs == dbStamp.mtimeNs,
           existing.dbSize == dbStamp.size,
           existing.walMtimeNs == walMtimeNs,
           existing.walSize == walSize {
            return SingleScanOutcome(updatedRecord: nil, newObservations: [])
        }

        let scan = scanStepsInDatabase(
            dbPath: dbPath,
            afterIdx: existingRecord?.lastScannedIdx ?? -1,
            initialAnchorModelId: existingRecord?.anchorModelId,
            initialAnchorEndedAtSec: existingRecord?.anchorEndedAtSec
        )
        let updated = CacheTTLTrackedFileRecord(
            dbMtimeNs: dbStamp.mtimeNs,
            dbSize: dbStamp.size,
            walMtimeNs: walMtimeNs,
            walSize: walSize,
            lastScannedIdx: scan.lastCommittedIdx,
            anchorModelId: scan.anchorModelId,
            anchorEndedAtSec: scan.anchorEndedAtSec,
            lastTouchedSec: nowSec
        )
        return SingleScanOutcome(updatedRecord: updated, newObservations: scan.collected)
    }

    private struct DatabaseScanResult {
        let lastCommittedIdx: Int
        let anchorModelId: Int?
        let anchorEndedAtSec: Double?
        let collected: [(modelId: Int, observation: CacheTTLObservation)]
    }

    private func scanStepsInDatabase(
        dbPath: String,
        afterIdx: Int,
        initialAnchorModelId: Int?,
        initialAnchorEndedAtSec: Double?
    ) -> DatabaseScanResult {
        var anchorModelId = initialAnchorModelId
        var anchorEndedAtSec = initialAnchorEndedAtSec
        var lastCommittedIdx = afterIdx
        var collected: [(modelId: Int, observation: CacheTTLObservation)] = []

        autoreleasepool {
            guard let db = try? SQLiteDatabaseHelper.openReadOnly(at: dbPath) else { return }
            defer { sqlite3_close(db) }
            readStepMetadataRows(db: db, afterIdx: afterIdx) { idx, stepType, metadata in
                if stepType == 23 {
                    anchorModelId = nil
                    anchorEndedAtSec = nil
                    lastCommittedIdx = idx
                    return true
                }
                guard let parsed = parsePlannerMetadata(metadata) else {
                    return false
                }
                if let obs = buildObservationIfValid(
                    parsed: parsed,
                    anchorModelId: anchorModelId,
                    anchorEndedAtSec: anchorEndedAtSec
                ) {
                    collected.append((parsed.modelId, obs))
                }
                anchorModelId = parsed.modelId
                anchorEndedAtSec = parsed.endTime
                lastCommittedIdx = idx
                return true
            }
        }
        return DatabaseScanResult(
            lastCommittedIdx: lastCommittedIdx,
            anchorModelId: anchorModelId,
            anchorEndedAtSec: anchorEndedAtSec,
            collected: collected
        )
    }

    private func buildObservationIfValid(
        parsed: ParsedStepMetadata,
        anchorModelId: Int?,
        anchorEndedAtSec: Double?
    ) -> CacheTTLObservation? {
        guard let prevModel = anchorModelId,
              let prevEnd = anchorEndedAtSec,
              prevModel == parsed.modelId,
              parsed.startTime > prevEnd,
              parsed.contextTokens >= CacheTTLEstimator.minContextTokens else {
            return nil
        }
        let gapSec = parsed.startTime - prevEnd
        guard gapSec >= CacheTTLEstimator.minGapSec && gapSec <= CacheTTLEstimator.maxGapSec else {
            return nil
        }
        let hitRatio = Double(parsed.cachedTokens) / Double(parsed.contextTokens)
        return CacheTTLObservation(
            observedAtSec: parsed.startTime,
            gapSec: gapSec,
            isExpired: hitRatio < CacheTTLEstimator.expiredHitRatioThreshold
        )
    }

    func appendObservations(
        _ additions: [(modelId: Int, observation: CacheTTLObservation)],
        into dict: inout [Int: [CacheTTLObservation]]
    ) {
        var affectedModels = Set<Int>()
        for (modelId, obs) in additions where modelId > 0 {
            dict[modelId, default: []].append(obs)
            affectedModels.insert(modelId)
        }
        for modelId in affectedModels {
            guard var list = dict[modelId] else { continue }
            if list.count > Self.maxObservationsPerModel {
                list.sort { $0.observedAtSec < $1.observedAtSec }
                dict[modelId] = Array(list.suffix(Self.maxObservationsPerModel))
            }
        }
    }

    func pruneTrackedFiles(in state: inout CacheTTLTrackerMemoryState) {
        guard state.fileRecords.count > Self.maxTrackedFiles else { return }
        let sortedKeys = state.fileRecords
            .sorted { $0.value.lastTouchedSec > $1.value.lastTouchedSec }
            .prefix(Self.maxTrackedFiles)
            .map(\.key)
        let keep = Set(sortedKeys)
        state.fileRecords = state.fileRecords.filter { keep.contains($0.key) }
    }
}

private extension CacheTTLProfileTracker {
    struct ParsedStepMetadata {
        let modelId: Int
        let startTime: Double
        let endTime: Double
        let cachedTokens: Int
        let contextTokens: Int
    }

    func readStepMetadataRows(
        db: OpaquePointer,
        afterIdx: Int,
        handler: (Int, Int, Data?) -> Bool
    ) {
        let sql = """
            SELECT idx, step_type, metadata FROM steps
            WHERE step_type IN (15, 23) AND idx > ? AND metadata IS NOT NULL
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
            let stepType = Int(sqlite3_column_int64(validStmt, 1))
            let metadata = SQLiteDatabaseHelper.readBlobColumn(validStmt, index: 2)
            if !handler(idx, stepType, metadata) {
                break
            }
        }
    }

    func parsePlannerMetadata(_ data: Data?) -> ParsedStepMetadata? {
        guard let data, !data.isEmpty else { return nil }
        let meta = ProtobufWireDecoder.decode(data)
        guard let usage = meta.getSubmessage(9) else { return nil }
        let usageModel = usage.getVarint(1)
        let modelId = usageModel != 0 ? usageModel : meta.getVarint(11)
        let startTime = ProtobufWireDecoder.parseTimestamp(from: meta.getData(1))
        let endTime = ProtobufWireDecoder.parseTimestamp(from: meta.getData(7))
        guard modelId > 0, startTime > 0, endTime > 0 else { return nil }

        let inputTokens = usage.getVarint(2)
        let cachedTokens = usage.getVarint(5)
        let contextTokens = inputTokens + cachedTokens
        return ParsedStepMetadata(
            modelId: modelId,
            startTime: startTime,
            endTime: endTime,
            cachedTokens: cachedTokens,
            contextTokens: contextTokens
        )
    }
}
