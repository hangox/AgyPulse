import Foundation
import os
import SQLite3

/// Swarm 成员轻量尾行缓存条目（仅缓存最近 6 行元数据，绝不常驻大体积 step_payload）
private struct SwarmTailCacheEntry {
    let dbStamp: FileStamp?
    let walStamp: FileStamp?
    let recentRows: [RawRecentStatusRow]
}

private struct SwarmTailCacheState {
    var entries: [String: SwarmTailCacheEntry] = [:]
    var lruOrder: [String] = []
}

private enum SwarmActivityTailCache {
    static let maxEntries = 12
    static let lock = OSAllocatedUnfairLock(initialState: SwarmTailCacheState())
}

extension ConversationSQLiteReader {
    /// 只读探测指定会话的实时活动状态（优先复用 FileStamp 缓存，不挤占主会话 5-LRU 槽位）
    public func probeLiveActivity(
        conversationId: String,
        summaryRunStatus: ConversationSummaryRunStatus? = nil
    ) -> LiveActivity? {
        guard Self.isValidConversationId(conversationId) else {
            return nil
        }

        let dbURL = antigravityDir
            .appendingPathComponent("conversations")
            .appendingPathComponent("\(conversationId).db")
        let dbPath = dbURL.path
        let dbStamp = SQLiteDatabaseHelper.fileStamp(atPath: dbPath)
        guard dbStamp != nil else {
            removeSwarmTailCacheEntry(for: dbPath)
            return nil
        }
        let walStamp = SQLiteDatabaseHelper.fileStamp(atPath: "\(dbPath)-wal")

        if let cachedRows = readCachedSwarmTailRows(dbPath: dbPath, dbStamp: dbStamp, walStamp: walStamp) {
            return StepRowParser.detectLiveActivity(
                recentRows: cachedRows,
                nowSec: nowProvider().timeIntervalSince1970,
                latestContextTokens: 0,
                summaryRunStatus: summaryRunStatus
            )
        }

        guard let rows = querySwarmTailRowsReadOnly(dbPath: dbPath) else {
            return nil
        }
        storeSwarmTailCacheEntry(
            SwarmTailCacheEntry(dbStamp: dbStamp, walStamp: walStamp, recentRows: rows),
            for: dbPath
        )
        return StepRowParser.detectLiveActivity(
            recentRows: rows,
            nowSec: nowProvider().timeIntervalSince1970,
            latestContextTokens: 0,
            summaryRunStatus: summaryRunStatus
        )
    }

    private func querySwarmTailRowsReadOnly(dbPath: String) -> [RawRecentStatusRow]? {
        guard let db = try? SQLiteDatabaseHelper.openReadOnly(at: dbPath) else {
            return nil
        }
        defer { sqlite3_close(db) }
        return try? SQLiteDatabaseHelper.queryRecentStatusRows(db: db)
    }

    private func readCachedSwarmTailRows(
        dbPath: String,
        dbStamp: FileStamp?,
        walStamp: FileStamp?
    ) -> [RawRecentStatusRow]? {
        SwarmActivityTailCache.lock.withLock { state in
            guard let entry = state.entries[dbPath],
                  entry.dbStamp == dbStamp,
                  entry.walStamp == walStamp else {
                return nil
            }
            state.lruOrder.removeAll { $0 == dbPath }
            state.lruOrder.append(dbPath)
            return entry.recentRows
        }
    }

    private func storeSwarmTailCacheEntry(_ entry: SwarmTailCacheEntry, for dbPath: String) {
        SwarmActivityTailCache.lock.withLock { state in
            state.entries[dbPath] = entry
            state.lruOrder.removeAll { $0 == dbPath }
            state.lruOrder.append(dbPath)
            while state.lruOrder.count > SwarmActivityTailCache.maxEntries {
                let evicted = state.lruOrder.removeFirst()
                state.entries.removeValue(forKey: evicted)
            }
        }
    }

    private func removeSwarmTailCacheEntry(for dbPath: String) {
        SwarmActivityTailCache.lock.withLock { state in
            state.entries.removeValue(forKey: dbPath)
            state.lruOrder.removeAll { $0 == dbPath }
        }
    }
}

extension SwarmSessionDetector {
    /// 探测当前会话 Swarm 并补全各活跃成员的只读任务描述
    func detectEnriched(
        antigravityDir: URL,
        targetId: String,
        liveActivity: LiveActivity,
        summaryStatuses: [String: ConversationSummaryRunStatus],
        sqliteReader: ConversationSQLiteReader
    ) -> SwarmSessionSnapshot? {
        guard let raw = detect(
            antigravityDir: antigravityDir,
            conversationId: targetId,
            summaryStatuses: summaryStatuses
        ) else {
            return nil
        }
        return Self.enrichMemberWorkStatuses(
            in: raw,
            activeConversationId: targetId,
            activeLiveActivity: liveActivity,
            summaryStatuses: summaryStatuses,
            probe: { convId, summaryStatus in
                sqliteReader.probeLiveActivity(conversationId: convId, summaryRunStatus: summaryStatus)
            }
        )
    }
}
