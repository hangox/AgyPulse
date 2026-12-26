import Darwin.malloc
import Foundation
import os
import SQLite3

/// SQLite 只读访问异常定义
enum SQLiteReaderError: Error {
    case openFailed(code: Int32)
    case prepareFailed(code: Int32)
    case stepFailed(code: Int32)
}

/// 单个会话的增量缓存槽位（仅存轻量级 StepMetrics、用户输入与编排事件，不保留原始 BLOB）
struct CachedConversationEntry {
    var doneSteps: [Int: StepMetrics] = [:]
    var maxDoneIdx: Int = -1
    var doneUserInputs: [Int: UserInputEntry] = [:]
    var doneCompactSteps: [Int: CompactStepEntry] = [:]
    var maxCompactIdx: Int = -1
    var orchestratorEvents: [OrchestratorPhaseEvent] = []
    var maxOrchestratorIdx: Int = -1
    var sortedTimingAnchors: [SessionStepTimingAnchor] = []
    var completedAfterGap: [Int: SessionStepTimingAnchor] = [:]
    var maxTimingAnchorIdx: Int = -1
    var lastAllSteps: [StepMetrics] = []
    var lastAllUserInputs: [UserInputEntry] = []
    var lastAllCompactSteps: [CompactStepEntry] = []
    var lastLiveActivity: LiveActivity = .waitingForData
    var lastOrchestrator: OrchestratorSessionInfo?
    var lastCompactCount: Int = 0
    var lastCompactDurationSec: Double?
    var parsedPayloadCount: Int = 0
    var lastDbStamp: FileStamp?
    var lastWalStamp: FileStamp?
    var lastRecentRows: [RawRecentStatusRow] = []
    var lastAnnotationPlanExecute: Bool = false
    var hasCachedFileSnapshot: Bool = false
    var lastGenMetadataIdx: Int = -1
    var lastContextComposition: ContextCompositionSnapshot?
}

/// 线程安全有界 LRU 状态容器
struct SQLiteReaderCacheState {
    var lruOrder: [String] = []
    var entries: [String: CachedConversationEntry] = [:]
    var cachedRecentList: [ConversationListItem] = []
    var lastRecentScanTime: TimeInterval = 0
    var cachedConvDirStamp: FileStamp?
    var cachedSummaryDbStamp: FileStamp?
    var cachedSummaryWalStamp: FileStamp?
    var cachedSummaryTitles: [String: String] = [:]
    var cachedRunStatusDbStamp: FileStamp?
    var cachedRunStatusWalStamp: FileStamp?
    var cachedSummaryRunStatuses: [String: ConversationSummaryRunStatus] = [:]
    var cachedAnnotationTitles: [String: (stamp: FileStamp, title: String?)] = [:]
}

/// Antigravity 对话 SQLite 只读增量解析器（含 5 会话有界 LRU 缓存与写锁回退保护）
public final class ConversationSQLiteReader: Sendable {
    public static let maxCachedConversations = 5
    public static let defaultStepLimit = 40
    public static let maxStepLimit = 2000
    public static let trendBarCount = 24
    public static let busyTimeoutMs: Int32 = 3000
    public static let recentListTTL: TimeInterval = 5.0
    public static let minForceRecentScanInterval: TimeInterval = 1.5

    public let antigravityDir: URL
    public let modelCatalog: ModelCatalog
    let nowProvider: @Sendable () -> Date
    let cacheLock = OSAllocatedUnfairLock(initialState: SQLiteReaderCacheState())

    public init(
        antigravityDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity"),
        modelCatalog: ModelCatalog = .shared,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.antigravityDir = antigravityDir
        self.modelCatalog = modelCatalog
        self.nowProvider = nowProvider
    }

    /// 校验会话 ID 是否严格匹配 ^[a-zA-Z0-9_-]{1,128}$，防止路径穿越攻击
    public static func isValidConversationId(_ rawId: String) -> Bool {
        let utf8 = rawId.utf8
        guard (1 ... 128).contains(utf8.count) else { return false }
        for byte in utf8 {
            let isAlnum = (48 ... 57).contains(byte)
                || (65 ... 90).contains(byte)
                || (97 ... 122).contains(byte)
            if !isAlnum && byte != 45 && byte != 95 {
                return false
            }
        }
        return true
    }

    /// 规范化请求步骤上限（非法或 <=0 回退 40，超过 2000 截断到 2000）
    public static func normalizeStepLimit(_ rawLimit: Int?) -> Int {
        guard let rawLimit, rawLimit > 0 else { return defaultStepLimit }
        return min(maxStepLimit, max(1, rawLimit))
    }

    /// 返回当前 LRU 缓存中的会话 ID 顺序（从最旧到最新）
    public func cachedConversationIds() -> [String] {
        cacheLock.withLock { $0.lruOrder }
    }

    /// 返回指定会话累计执行过的 step_payload 解包次数
    public func parsedPayloadCount(for conversationId: String) -> Int {
        cacheLock.withLock { $0.entries[conversationId]?.parsedPayloadCount ?? 0 }
    }

    /// 增量解析指定会话的速率统计与步骤时间轴；写锁冲突时安全回退上次有效快照
    func parseConversationStats(
        conversationId: String,
        stepLimit: Int? = nil,
        annotationPlanExecute: Bool,
        summaryStatuses: [String: ConversationSummaryRunStatus]?
    ) -> ConversationStatsSnapshot {
        let clampedLimit = Self.normalizeStepLimit(stepLimit)
        let emptyResult = ConversationStatsSnapshot.empty(
            conversationId: conversationId,
            appliedLimit: clampedLimit,
            maxStepLimit: Self.maxStepLimit
        )
        guard Self.isValidConversationId(conversationId) else { return emptyResult }

        let dbURL = antigravityDir
            .appendingPathComponent("conversations")
            .appendingPathComponent("\(conversationId).db")
        guard let dbStamp = SQLiteDatabaseHelper.fileStamp(atPath: dbURL.path) else { return emptyResult }

        let sliceOptions = SnapshotSliceOptions(
            clampedLimit: clampedLimit,
            maxStepLimit: Self.maxStepLimit,
            trendBarCount: Self.trendBarCount
        )
        let initialEntry = cacheLock.withLock { state in
            touchOrCreateCacheEntry(for: conversationId, in: &state)
        }
        let walStamp = SQLiteDatabaseHelper.fileStamp(atPath: "\(dbURL.path)-wal")
        if initialEntry.hasCachedFileSnapshot,
           initialEntry.lastAnnotationPlanExecute == annotationPlanExecute,
           initialEntry.lastDbStamp == dbStamp,
           initialEntry.lastWalStamp == walStamp {
            return buildSnapshotFromCachedEntry(
                conversationId: conversationId,
                entry: initialEntry,
                sliceOptions: sliceOptions, summaryStatuses: summaryStatuses
            )
        }

        let request = SnapshotStreamRequest(
            conversationId: conversationId, dbPath: dbURL.path,
            dbStamp: dbStamp, walStamp: walStamp,
            sliceOptions: sliceOptions, annotationPlanExecute: annotationPlanExecute, summaryStatuses: summaryStatuses
        )
        return executeSnapshotStreamOrFallback(request: request, initialEntry: initialEntry, emptyResult: emptyResult)
    }
}

// MARK: - 内部 SQLite 查询与 LRU 缓存合并

extension ConversationSQLiteReader {
    struct SnapshotStreamRequest {
        let conversationId: String
        let dbPath: String
        let dbStamp: FileStamp?
        let walStamp: FileStamp?
        let sliceOptions: SnapshotSliceOptions
        let annotationPlanExecute: Bool
        let summaryStatuses: [String: ConversationSummaryRunStatus]?
    }

    func buildSnapshotFromCachedEntry(
        conversationId: String,
        entry: CachedConversationEntry,
        sliceOptions: SnapshotSliceOptions, summaryStatuses: [String: ConversationSummaryRunStatus]?
    ) -> ConversationStatsSnapshot {
        let summaryRunStatus = (summaryStatuses ?? resolveAllSummaryRunStatuses())[conversationId]
        let liveActivity = StepRowParser.detectLiveActivity(
            recentRows: entry.lastRecentRows,
            nowSec: nowProvider().timeIntervalSince1970,
            latestContextTokens: entry.lastAllSteps.last?.contextTokens ?? 0,
            summaryRunStatus: summaryRunStatus
        )
        return StepRowParser.buildStatsSnapshot(
            conversationId: conversationId,
            allSteps: entry.lastAllSteps,
            allUserInputs: entry.lastAllUserInputs,
            allCompactSteps: entry.lastAllCompactSteps,
            liveActivity: liveActivity,
            options: sliceOptions,
            orchestrator: entry.lastOrchestrator,
            compactCount: entry.lastCompactCount,
            lastCompactDurationSec: entry.lastCompactDurationSec,
            contextComposition: entry.lastContextComposition
        )
    }

    func touchOrCreateCacheEntry(
        for conversationId: String,
        in state: inout SQLiteReaderCacheState
    ) -> CachedConversationEntry {
        if let existing = state.entries[conversationId] {
            state.lruOrder.removeAll { $0 == conversationId }
            state.lruOrder.append(conversationId)
            return existing
        }
        while state.lruOrder.count >= Self.maxCachedConversations {
            let oldestKey = state.lruOrder.removeFirst()
            state.entries.removeValue(forKey: oldestKey)
        }
        let fresh = CachedConversationEntry()
        state.lruOrder.append(conversationId)
        state.entries[conversationId] = fresh
        return fresh
    }

    struct DatabaseIncrementalBatch {
        let transientSteps: [StepMetrics]
        let allOrchestratorEvents: [OrchestratorPhaseEvent]
        let allUserInputs: [UserInputEntry]
        let allCompactSteps: [CompactStepEntry]
        let recentRows: [RawRecentStatusRow]
        let compactStats: SQLiteDatabaseHelper.CompletedCompactStats
        let streamedRowCount: Int
        let contextComposition: ContextCompositionSnapshot?
        let parsedLargeGenBlob: Bool
    }

    func streamAndBuildSnapshot(
        request: SnapshotStreamRequest,
        initialEntry: CachedConversationEntry,
        forceImmutable: Bool = false
    ) throws -> ConversationStatsSnapshot {
        var working = initialEntry
        if let old = initialEntry.lastDbStamp, let new = request.dbStamp, old.inode != new.inode || old.size > new.size {
            working = CachedConversationEntry()
        }
        let batch = try readIncrementalDatabaseBatch(dbPath: request.dbPath, working: &working, forceImmutable: forceImmutable)
        if batch.streamedRowCount > 8 || batch.parsedLargeGenBlob {
            malloc_zone_pressure_relief(nil, 0)
        }

        var allSteps = Array(working.doneSteps.values) + batch.transientSteps
        allSteps.sort { $0.idx < $1.idx }

        let summaryRunStatus = (request.summaryStatuses ?? resolveAllSummaryRunStatuses())[request.conversationId]
        let liveActivity = StepRowParser.detectLiveActivity(
            recentRows: batch.recentRows,
            nowSec: nowProvider().timeIntervalSince1970,
            latestContextTokens: allSteps.last?.contextTokens ?? 0,
            summaryRunStatus: summaryRunStatus
        )
        let orchestrator = StepRowParser.resolveOrchestratorSession(
            allSteps: &allSteps,
            events: batch.allOrchestratorEvents,
            annotationPlanExecute: request.annotationPlanExecute
        )
        working.lastAllSteps = allSteps
        working.lastAllUserInputs = batch.allUserInputs
        working.lastAllCompactSteps = batch.allCompactSteps
        working.lastLiveActivity = liveActivity
        working.lastOrchestrator = orchestrator
        working.lastCompactCount = batch.compactStats.count
        working.lastCompactDurationSec = batch.compactStats.lastDurationSec
        working.lastDbStamp = request.dbStamp
        working.lastWalStamp = request.walStamp
        working.lastRecentRows = batch.recentRows
        working.lastAnnotationPlanExecute = request.annotationPlanExecute
        working.hasCachedFileSnapshot = true
        saveCachedEntry(working, for: request.conversationId)

        return StepRowParser.buildStatsSnapshot(
            conversationId: request.conversationId,
            allSteps: allSteps,
            allUserInputs: batch.allUserInputs,
            allCompactSteps: batch.allCompactSteps,
            liveActivity: liveActivity,
            options: request.sliceOptions,
            orchestrator: orchestrator,
            compactCount: batch.compactStats.count,
            lastCompactDurationSec: batch.compactStats.lastDurationSec,
            contextComposition: batch.contextComposition
        )
    }

    func readIncrementalDatabaseBatch(
        dbPath: String,
        working: inout CachedConversationEntry,
        forceImmutable: Bool = false
    ) throws -> DatabaseIncrementalBatch {
        let dbHandle = try openDatabaseHandle(dbPath: dbPath, forceImmutable: forceImmutable)
        defer { sqlite3_close(dbHandle) }

        let (dbCount, dbMaxIdx) = try SQLiteDatabaseHelper.queryStepBounds(db: dbHandle)
        let latestAnyIdx = (try? SQLiteDatabaseHelper.queryLatestStepIdx(db: dbHandle)) ?? -1
        let shouldReset = dbMaxIdx < working.maxDoneIdx || dbCount < working.doneSteps.count
        resetIncrementalCachesIfNeeded(shouldReset: shouldReset, latestAnyIdx: latestAnyIdx, working: &working)

        var transientSteps: [StepMetrics] = []
        var canAdvanceMaxDone = true
        var streamedRowCount = 0
        try SQLiteDatabaseHelper.forEachNewPlannerRow(
            db: dbHandle,
            afterIdx: shouldReset ? -1 : working.maxDoneIdx
        ) { row in
            streamedRowCount += 1
            consumePlannerRow(
                row, dbMaxIdx: dbMaxIdx, canAdvanceMaxDone: &canAdvanceMaxDone,
                transientSteps: &transientSteps, into: &working
            )
        }
        try queryAndMergeCompactSteps(db: dbHandle, working: &working)
        enrichUnknownModelLabels(db: dbHandle, working: &working, transientSteps: &transientSteps)
        let allCompactSteps = working.doneCompactSteps.values.sorted { $0.idx < $1.idx }

        let eventBatch = try SQLiteDatabaseHelper.queryOrchestratorEvents(db: dbHandle, afterIdx: working.maxOrchestratorIdx)
        working.orchestratorEvents.append(contentsOf: eventBatch.terminalEvents)
        working.maxOrchestratorIdx = eventBatch.maxTerminalIdx
        let allUserInputs = mergeUserInputs(into: &working, eventBatch: eventBatch)
        let compactStats = SQLiteDatabaseHelper.CompletedCompactStats(
            count: allCompactSteps.count, lastDurationSec: allCompactSteps.last?.durationSec
        )
        try queryAndMergeTimingAnchors(
            db: dbHandle, working: &working, shouldReset: shouldReset, latestAnyIdx: latestAnyIdx
        )
        let gen = SQLiteDatabaseHelper.resolveLatestContextComposition(
            db: dbHandle, cachedIdx: &working.lastGenMetadataIdx, cachedSnapshot: &working.lastContextComposition
        )
        return DatabaseIncrementalBatch(
            transientSteps: transientSteps, allOrchestratorEvents: working.orchestratorEvents + eventBatch.transientEvents,
            allUserInputs: allUserInputs, allCompactSteps: allCompactSteps,
            recentRows: try SQLiteDatabaseHelper.queryRecentStatusRows(db: dbHandle),
            compactStats: compactStats,
            streamedRowCount: streamedRowCount, contextComposition: gen.snapshot, parsedLargeGenBlob: gen.parsedLargeBlob
        )
    }

    private func queryAndMergeCompactSteps(
        db: OpaquePointer,
        working: inout CachedConversationEntry
    ) throws {
        let compactBatch = try SQLiteDatabaseHelper.queryCompactSteps(
            db: db, afterIdx: working.maxCompactIdx, modelCatalog: modelCatalog
        )
        for compact in compactBatch.terminalCompacts {
            working.doneCompactSteps[compact.idx] = compact
        }
        working.maxCompactIdx = compactBatch.maxTerminalIdx
    }

    func saveCachedEntry(_ entry: CachedConversationEntry, for conversationId: String) {
        cacheLock.withLock { state in
            if state.entries[conversationId] != nil {
                state.entries[conversationId] = entry
            }
        }
    }

    func consumePlannerRow(
        _ row: RawPlannerRow,
        dbMaxIdx: Int,
        canAdvanceMaxDone: inout Bool,
        transientSteps: inout [StepMetrics],
        into working: inout CachedConversationEntry
    ) {
        let isTerminal = StepRowParser.isTerminalStatus(row.status)
        // 早期未完成行会卡住游标，越过缺口时复用已解析的终态步骤。
        if isTerminal, working.doneSteps[row.idx] != nil {
            if canAdvanceMaxDone { working.maxDoneIdx = row.idx }
            return
        }
        if row.stepPayload != nil {
            working.parsedPayloadCount += 1
        }
        guard let parsed = StepRowParser.parsePlannerRow(row, modelCatalog: modelCatalog) else {
            if isTerminal || row.idx < dbMaxIdx {
                if canAdvanceMaxDone { working.maxDoneIdx = row.idx }
            } else {
                canAdvanceMaxDone = false
            }
            return
        }

        if isTerminal {
            working.doneSteps[row.idx] = parsed
            if canAdvanceMaxDone { working.maxDoneIdx = row.idx }
        } else {
            canAdvanceMaxDone = false
            transientSteps.append(parsed)
        }
    }
}
