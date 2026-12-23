import Foundation

/// ConversationSQLiteReader 最近活跃会话目录扫描、摘要/标注按需指纹缓存扩展
extension ConversationSQLiteReader {
    public func parseConversationStats(
        conversationId: String,
        stepLimit: Int? = nil,
        annotationPlanExecute: Bool = false
    ) -> ConversationStatsSnapshot {
        parseConversationStats(
            conversationId: conversationId, stepLimit: stepLimit,
            annotationPlanExecute: annotationPlanExecute, summaryStatuses: nil
        )
    }

    /// 扫描最近活跃会话列表（5s TTL + 目录/摘要指纹节流 + 按需单文件兜底标题，消除全量目录重扫）
    public func getRecentConversations(
        limit: Int = 15,
        forceRefresh: Bool = false
    ) -> [ConversationListItem] {
        let clampedCount = max(1, limit)
        let nowTs = nowProvider().timeIntervalSince1970

        if !forceRefresh, let cached = readCachedRecentList(nowTs: nowTs, limit: clampedCount) {
            return cached
        }

        let convDir = antigravityDir.appendingPathComponent("conversations")
        guard let dirStamp = SQLiteDatabaseHelper.fileStamp(atPath: convDir.path) else {
            return []
        }
        let summaryStamps = readSummaryStamps()

        if forceRefresh,
           let throttled = readThrottledForceRecentList(
               nowTs: nowTs,
               limit: clampedCount,
               dirStamp: dirStamp,
               summaryStamps: summaryStamps
           ) {
            return throttled
        }

        return scanRecentConversationsFromDisk(
            convDir: convDir,
            dirStamp: dirStamp,
            summaryStamps: summaryStamps,
            nowTs: nowTs,
            limit: clampedCount
        )
    }
    /// 读取并按 `FileStamp` 缓存单会话全局运行态，确保无单库改动时也能实时感知强行终止
    func resolveSummaryRunStatus(for conversationId: String) -> ConversationSummaryRunStatus? {
        resolveAllSummaryRunStatuses()[conversationId]
    }

    /// 读取并按 `FileStamp` 缓存全部会话运行态（供单会话判定与 Swarm 父子关系探测共享）
    func resolveAllSummaryRunStatuses() -> [String: ConversationSummaryRunStatus] {
        let stamps = readSummaryStamps()
        guard stamps.db != nil else {
            cacheLock.withLock { state in
                state.cachedRunStatusDbStamp = nil
                state.cachedRunStatusWalStamp = nil
                state.cachedSummaryRunStatuses = [:]
            }
            return [:]
        }

        if let cached = cacheLock.withLock({ state -> [String: ConversationSummaryRunStatus]? in
            guard state.cachedRunStatusDbStamp == stamps.db,
                  state.cachedRunStatusWalStamp == stamps.wal else {
                return nil
            }
            return state.cachedSummaryRunStatuses
        }) {
            return cached
        }

        let fresh = SQLiteDatabaseHelper.readSummaryRunStatuses(in: antigravityDir)
        cacheLock.withLock { state in
            state.cachedRunStatusDbStamp = stamps.db
            state.cachedRunStatusWalStamp = stamps.wal
            state.cachedSummaryRunStatuses = fresh
        }
        return fresh
    }
}

private extension ConversationSQLiteReader {
    func scanRecentConversationsFromDisk(
        convDir: URL,
        dirStamp: FileStamp,
        summaryStamps: (db: FileStamp?, wal: FileStamp?),
        nowTs: TimeInterval,
        limit: Int
    ) -> [ConversationListItem] {
        guard let fileNames = try? FileManager.default.contentsOfDirectory(atPath: convDir.path) else {
            return cacheLock.withLock { Array($0.cachedRecentList.prefix(limit)) }
        }

        let summaryTitles = resolveSummaryTitlesWithCache(stamps: summaryStamps)
        let walFiles = Set(fileNames.filter { $0.hasSuffix(".db-wal") })
        var items: [(id: String, mtimeMs: Double)] = []
        items.reserveCapacity(fileNames.count)
        let convDirPath = convDir.path
        for fileName in fileNames where fileName.hasSuffix(".db") {
            let convId = String(fileName.dropLast(3))
            guard Self.isValidConversationId(convId) else { continue }
            let modification = FastFileStat.latestDatabaseModification(
                path: convDirPath + "/" + fileName, fileName: fileName, walFiles: walFiles
            )
            items.append((convId, modification * 1000))
        }

        // 先排序再读取标注。较老会话不进入最近列表，无需为其查询文件或解码标题。
        items.sort { $0.mtimeMs > $1.mtimeMs }
        let top25 = items.prefix(25).map { item in
            let title = summaryTitles[item.id]
                ?? resolveAnnotationTitleWithCache(conversationId: item.id)
                ?? String(item.id.prefix(8))
            return ConversationListItem(id: item.id, title: title, mtimeMs: item.mtimeMs)
        }
        cacheLock.withLock { state in
            let retained = Set(top25.map(\.id))
            state.cachedAnnotationTitles = state.cachedAnnotationTitles.filter { retained.contains($0.key) }
            state.cachedRecentList = top25
            state.lastRecentScanTime = nowTs
            state.cachedConvDirStamp = dirStamp
        }
        return Array(top25.prefix(limit))
    }

    func readCachedRecentList(nowTs: TimeInterval, limit: Int) -> [ConversationListItem]? {
        cacheLock.withLock { state in
            if nowTs >= state.lastRecentScanTime,
               nowTs - state.lastRecentScanTime < Self.recentListTTL,
               !state.cachedRecentList.isEmpty {
                return Array(state.cachedRecentList.prefix(limit))
            }
            return nil
        }
    }

    func readThrottledForceRecentList(
        nowTs: TimeInterval,
        limit: Int,
        dirStamp: FileStamp,
        summaryStamps: (db: FileStamp?, wal: FileStamp?)
    ) -> [ConversationListItem]? {
        cacheLock.withLock { state in
            guard !state.cachedRecentList.isEmpty,
                  nowTs >= state.lastRecentScanTime,
                  (nowTs - state.lastRecentScanTime) < Self.minForceRecentScanInterval,
                  state.cachedConvDirStamp == dirStamp,
                  state.cachedSummaryDbStamp == summaryStamps.db,
                  state.cachedSummaryWalStamp == summaryStamps.wal else {
                return nil
            }
            return Array(state.cachedRecentList.prefix(limit))
        }
    }

    func readSummaryStamps() -> (db: FileStamp?, wal: FileStamp?) {
        let summaryPath = antigravityDir.appendingPathComponent("conversation_summaries.db").path
        return (
            db: SQLiteDatabaseHelper.fileStamp(atPath: summaryPath),
            wal: SQLiteDatabaseHelper.fileStamp(atPath: "\(summaryPath)-wal")
        )
    }

    func resolveSummaryTitlesWithCache(stamps: (db: FileStamp?, wal: FileStamp?)) -> [String: String] {
        if let cached = cacheLock.withLock({ state -> [String: String]? in
            guard state.cachedSummaryDbStamp == stamps.db,
                  state.cachedSummaryWalStamp == stamps.wal,
                  stamps.db != nil else {
                return nil
            }
            return state.cachedSummaryTitles
        }) {
            return cached
        }
        let fresh = SQLiteDatabaseHelper.readSummaryTitles(in: antigravityDir)
        cacheLock.withLock { state in
            state.cachedSummaryDbStamp = stamps.db
            state.cachedSummaryWalStamp = stamps.wal
            state.cachedSummaryTitles = fresh
        }
        return fresh
    }

    func resolveAnnotationTitleWithCache(conversationId: String) -> String? {
        let annPath = antigravityDir
            .appendingPathComponent("annotations", isDirectory: true)
            .appendingPathComponent("\(conversationId).pbtxt", isDirectory: false)
            .path
        guard let stamp = SQLiteDatabaseHelper.fileStamp(atPath: annPath) else {
            return nil
        }
        if let cached = cacheLock.withLock({ $0.cachedAnnotationTitles[conversationId] }),
           cached.stamp == stamp {
            return cached.title
        }
        let title = SQLiteDatabaseHelper.readSingleAnnotationTitle(in: antigravityDir, conversationId: conversationId)
        cacheLock.withLock { state in
            state.cachedAnnotationTitles[conversationId] = (stamp: stamp, title: title)
        }
        return title
    }
}
