import Foundation
import SQLite3

/// CodexStateSQLiteReader 历史及已归档会话窗口标题兜底查询扩展
extension CodexStateSQLiteReader {
    /// 当近 80 条活跃线程未命中窗口标题时，按需查询全量历史及已归档线程（按 DBStamp + 标题缓存）
    public func findThreadMatchingWindowTitle(_ windowTitle: String?) -> CodexThreadRecord? {
        guard !Self.isBlankWindowTitle(windowTitle) else {
            return nil
        }
        let normalizedTitle = Self.normalizeTitle(windowTitle)
        let stamp = readDBStamp(for: stateDBURL)
        guard stamp.main != nil else { return nil }

        let cacheKey = normalizedTitle.lowercased()
        let cachedHit: (found: Bool, value: CodexThreadRecord?) = lock.withLock { state in
            guard state.titleFallbackStamp == stamp,
                  let hit = state.titleFallbackResults[cacheKey] else {
                return (false, nil)
            }
            return (true, hit)
        }
        if cachedHit.found {
            return cachedHit.value
        }

        let matched = queryThreadMatchingTitleFromDisk(windowTitle: normalizedTitle)
        lock.withLock { state in
            if state.titleFallbackStamp != stamp || state.titleFallbackResults.count >= 16 {
                state.titleFallbackStamp = stamp
                state.titleFallbackResults.removeAll(keepingCapacity: true)
            }
            state.titleFallbackResults[cacheKey] = matched
        }
        return matched
    }
}

private extension CodexStateSQLiteReader {
    func queryThreadMatchingTitleFromDisk(windowTitle normalizedTitle: String) -> CodexThreadRecord? {
        guard let db = try? SQLiteDatabaseHelper.openReadOnly(at: stateDBURL.path) else {
            return nil
        }
        defer { sqlite3_close(db) }

        if let exactHit = matchExactName(db: db, normalizedTitle: normalizedTitle) {
            return exactHit
        }
        let stripped = normalizedTitle
            .replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard stripped.count >= 4 else { return nil }

        if let prefixHit = matchPrefixNameOrTitle(
            db: db,
            normalizedTitle: normalizedTitle,
            strippedPrefix: stripped
        ) {
            return prefixHit
        }
        return matchContainsTitle(db: db, normalizedTitle: normalizedTitle, stripped: stripped)
    }

    func matchExactName(db: OpaquePointer, normalizedTitle: String) -> CodexThreadRecord? {
        let exactSQL = """
            SELECT id, name, title, cwd, model, reasoning_effort, tokens_used,
                   COALESCE(updated_at_ms / 1000.0, updated_at) AS upd, rollout_path
            FROM threads
            WHERE name = ? COLLATE NOCASE
            ORDER BY archived ASC, updated_at DESC
            LIMIT 4
            """
        let rows = executeTitleQuery(db: db, sql: exactSQL, bindings: [normalizedTitle])
        return Self.resolveActiveThread(windowTitle: normalizedTitle, liveHints: nil, recentThreads: rows).thread
    }

    func matchPrefixNameOrTitle(
        db: OpaquePointer,
        normalizedTitle: String,
        strippedPrefix: String
    ) -> CodexThreadRecord? {
        let escapedPrefix = escapeSQLLikePattern(strippedPrefix) + "%"
        let prefixSQL = """
            SELECT id, name, title, cwd, model, reasoning_effort, tokens_used,
                   COALESCE(updated_at_ms / 1000.0, updated_at) AS upd, rollout_path
            FROM threads
            WHERE name LIKE ? ESCAPE '\\' OR title LIKE ? ESCAPE '\\'
            ORDER BY archived ASC, updated_at DESC
            LIMIT 16
            """
        let rows = executeTitleQuery(db: db, sql: prefixSQL, bindings: [escapedPrefix, escapedPrefix])
        return Self.resolveActiveThread(windowTitle: normalizedTitle, liveHints: nil, recentThreads: rows).thread
    }

    func matchContainsTitle(
        db: OpaquePointer,
        normalizedTitle: String,
        stripped: String
    ) -> CodexThreadRecord? {
        let containsSQL = """
            SELECT id, name, title, cwd, model, reasoning_effort, tokens_used,
                   COALESCE(updated_at_ms / 1000.0, updated_at) AS upd, rollout_path
            FROM threads
            WHERE instr(lower(title), lower(?)) > 0
            ORDER BY archived ASC, updated_at DESC
            LIMIT 12
            """
        let rows = executeTitleQuery(db: db, sql: containsSQL, bindings: [stripped])
        return Self.resolveActiveThread(windowTitle: normalizedTitle, liveHints: nil, recentThreads: rows).thread
    }

    func executeTitleQuery(db: OpaquePointer, sql: String, bindings: [String]) -> [CodexThreadRecord] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return []
        }
        defer { sqlite3_finalize(validStmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (idx, value) in bindings.enumerated() {
            sqlite3_bind_text(validStmt, Int32(idx + 1), value, -1, transient)
        }
        return readThreadRows(from: validStmt)
    }

    func escapeSQLLikePattern(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
