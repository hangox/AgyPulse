import Foundation
import SQLite3

/// CodexStateSQLiteReader 非本地会话目录（`sqlite/codex.db` 的 `local_thread_catalog`）只读查询扩展
extension CodexStateSQLiteReader {
    /// 当 `state_5.sqlite` 未命中本地线程时，查询 `codex.db` 是否为云端 ChatGPT/TPP 或远端主机会话
    public func findNonLocalConversationKind(matchingWindowTitle windowTitle: String?) -> CodexNonLocalConversationKind? {
        guard !Self.isBlankWindowTitle(windowTitle) else {
            return nil
        }
        let normalizedTitle = Self.normalizeTitle(windowTitle)
        let stamp = readDBStamp(for: catalogDBURL)
        guard stamp.main != nil else { return nil }

        let cacheKey = normalizedTitle.lowercased()
        let cachedHit: (found: Bool, value: CodexNonLocalConversationKind?) = lock.withLock { state in
            guard state.catalogFallbackStamp == stamp,
                  let hit = state.catalogFallbackResults[cacheKey] else {
                return (false, nil)
            }
            return (true, hit)
        }
        if cachedHit.found {
            return cachedHit.value
        }

        let matched = queryNonLocalKindFromCatalog(normalizedTitle: normalizedTitle)
        lock.withLock { state in
            if state.catalogFallbackStamp != stamp || state.catalogFallbackResults.count >= 16 {
                state.catalogFallbackStamp = stamp
                state.catalogFallbackResults.removeAll(keepingCapacity: true)
            }
            state.catalogFallbackResults[cacheKey] = matched
        }
        return matched
    }
}

private extension CodexStateSQLiteReader {
    struct CatalogMatchRow {
        let hostId: String
        let displayTitle: String
        let sourceKind: String
        let conversationOrigin: String
    }

    func queryNonLocalKindFromCatalog(normalizedTitle: String) -> CodexNonLocalConversationKind? {
        guard let db = try? SQLiteDatabaseHelper.openReadOnly(at: catalogDBURL.path) else {
            return nil
        }
        defer { sqlite3_close(db) }

        if let exact = queryExactCatalogRow(db: db, normalizedTitle: normalizedTitle) {
            return classifyNonLocalKind(row: exact)
        }
        let stripped = normalizedTitle
            .replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard stripped.count >= 4 else { return nil }

        if let fuzzy = queryPrefixCatalogRow(db: db, strippedPrefix: stripped) {
            return classifyNonLocalKind(row: fuzzy)
        }
        return nil
    }

    func queryExactCatalogRow(db: OpaquePointer, normalizedTitle: String) -> CatalogMatchRow? {
        let sql = """
            SELECT host_id, display_title, source_kind, COALESCE(conversation_origin, '')
            FROM local_thread_catalog
            WHERE host_id != 'local' AND display_title = ? COLLATE NOCASE
            ORDER BY source_updated_at DESC
            LIMIT 4
            """
        return executeCatalogQuery(db: db, sql: sql, bindings: [normalizedTitle]).first
    }

    func queryPrefixCatalogRow(db: OpaquePointer, strippedPrefix: String) -> CatalogMatchRow? {
        let escaped = escapeSQLLikeForCatalog(strippedPrefix) + "%"
        let sql = """
            SELECT host_id, display_title, source_kind, COALESCE(conversation_origin, '')
            FROM local_thread_catalog
            WHERE host_id != 'local' AND display_title LIKE ? ESCAPE '\\'
            ORDER BY source_updated_at DESC
            LIMIT 8
            """
        let lowerPrefix = strippedPrefix.lowercased()
        let rows = executeCatalogQuery(db: db, sql: sql, bindings: [escaped])
        return rows.first { row in
            let titleL = Self.normalizeTitle(row.displayTitle).lowercased()
            return !titleL.isEmpty && (titleL.hasPrefix(lowerPrefix) || lowerPrefix.hasPrefix(titleL))
        }
    }

    func executeCatalogQuery(db: OpaquePointer, sql: String, bindings: [String]) -> [CatalogMatchRow] {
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
        var rows: [CatalogMatchRow] = []
        while sqlite3_step(validStmt) == SQLITE_ROW {
            guard let hostId = SQLiteDatabaseHelper.readTextColumn(validStmt, index: 0), !hostId.isEmpty else {
                continue
            }
            let title = SQLiteDatabaseHelper.readTextColumn(validStmt, index: 1) ?? ""
            let sourceKind = SQLiteDatabaseHelper.readTextColumn(validStmt, index: 2) ?? ""
            let origin = SQLiteDatabaseHelper.readTextColumn(validStmt, index: 3) ?? ""
            rows.append(
                CatalogMatchRow(
                    hostId: hostId,
                    displayTitle: title,
                    sourceKind: sourceKind,
                    conversationOrigin: origin
                )
            )
        }
        return rows
    }

    func classifyNonLocalKind(row: CatalogMatchRow) -> CodexNonLocalConversationKind? {
        let sourceLower = row.sourceKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let originLower = row.conversationOrigin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if sourceLower == "chatgpt" || originLower == "tpp" {
            return .cloudChatGPT
        }
        if row.hostId.lowercased().hasPrefix("remote-") {
            return .remoteHost
        }
        return nil
    }

    func escapeSQLLikeForCatalog(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
