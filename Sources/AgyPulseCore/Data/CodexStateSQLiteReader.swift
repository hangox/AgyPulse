import Foundation
import os
import SQLite3

/// `~/.codex/state_5.sqlite` 中单个线程的轻量元数据摘要
public struct CodexThreadRecord: Equatable, Sendable {
    public let id: String
    public let name: String?
    public let title: String
    public let cwd: String
    public let model: String?
    public let reasoningEffort: String?
    public let tokensUsed: Int
    public let updatedAtSec: Double
    public let rolloutPath: String

    /// 对外展示的优选标题（优先短标题 `name`，缺失时取首条用户消息精简首行）
    public var displayTitle: String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return Self.compactFirstLine(from: title)
    }

    public init(
        id: String,
        name: String?,
        title: String,
        cwd: String,
        model: String?,
        reasoningEffort: String?,
        tokensUsed: Int,
        updatedAtSec: Double,
        rolloutPath: String
    ) {
        self.id = id
        self.name = name
        self.title = title
        self.cwd = cwd
        self.model = model
        self.reasoningEffort = reasoningEffort
        self.tokensUsed = tokensUsed
        self.updatedAtSec = updatedAtSec
        self.rolloutPath = rolloutPath
    }

    static func compactFirstLine(from rawTitle: String) -> String {
        let lines = rawTitle
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        let candidate = lines.first ?? rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.count <= 60 {
            return candidate
        }
        return String(candidate.prefix(60))
    }
}

/// 非本地 Codex 会话来源类型（`codex.db` 存在但不会写入本地 `state_5.sqlite` / rollout）
public enum CodexNonLocalConversationKind: String, Equatable, Sendable {
    /// ChatGPT 云端 / TPP 会话（支持本地执行器或内置浏览器）
    case cloudChatGPT
    /// 远程 SSH 或 remote-control 主机会话
    case remoteHost
}

/// 窗口到 Codex 线程的匹配结果
public struct CodexThreadResolution: Equatable, Sendable {
    public let thread: CodexThreadRecord?
    public let matchedByWindowTitle: Bool
    public let isBlankNewConversation: Bool
    public let nonLocalKind: CodexNonLocalConversationKind?

    public init(
        thread: CodexThreadRecord?,
        matchedByWindowTitle: Bool,
        isBlankNewConversation: Bool,
        nonLocalKind: CodexNonLocalConversationKind? = nil
    ) {
        self.thread = thread
        self.matchedByWindowTitle = matchedByWindowTitle
        self.isBlankNewConversation = isBlankNewConversation
        self.nonLocalKind = nonLocalKind
    }
}

/// 只读读取 `~/.codex/state_5.sqlite` 线程索引与 `~/.codex/.codex-global-state.sqlite` 主题配置
public final class CodexStateSQLiteReader: @unchecked Sendable {
    struct DBStamp: Equatable {
        let main: FileStamp?
        let wal: FileStamp?
    }

    struct CacheState {
        var threadsStamp: DBStamp?
        var threads: [CodexThreadRecord] = []
        var titleFallbackStamp: DBStamp?
        var titleFallbackResults: [String: CodexThreadRecord?] = [:]
        var catalogFallbackStamp: DBStamp?
        var catalogFallbackResults: [String: CodexNonLocalConversationKind?] = [:]
        var themeStamp: DBStamp?
        var themeSnapshot: AntigravityThemeSnapshot = .unavailable
    }

    static let blankWindowTitles: Set<String> = [
        "chatgpt", "codex", "new chat", "new thread", "新对话", "新线程", "新建对话",
    ]

    public let codexDir: URL
    public let stateDBURL: URL
    public let catalogDBURL: URL
    public let globalStateDBURL: URL
    let lock = OSAllocatedUnfairLock(initialState: CacheState())

    public init(
        codexDir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    ) {
        self.codexDir = codexDir
        self.stateDBURL = codexDir.appendingPathComponent("state_5.sqlite")
        self.catalogDBURL = codexDir.appendingPathComponent("sqlite/codex.db")
        self.globalStateDBURL = codexDir.appendingPathComponent(".codex-global-state.sqlite")
    }

    /// 查询最近活跃的未归档 Codex 线程列表（按 db+wal 文件指纹缓存）
    public func fetchRecentThreads(limit: Int = 80) -> [CodexThreadRecord] {
        let clampedLimit = max(1, min(200, limit))
        let stamp = readDBStamp(for: stateDBURL)
        let cached: [CodexThreadRecord]? = lock.withLock { state in
            guard state.threadsStamp == stamp, !state.threads.isEmpty || stamp.main == nil else {
                return nil
            }
            return state.threads
        }
        if let cached {
            return Array(cached.prefix(clampedLimit))
        }

        let loaded = queryThreadsFromDisk(limit: max(80, clampedLimit))
        lock.withLock { state in
            state.threadsStamp = stamp
            state.threads = loaded
        }
        return Array(loaded.prefix(clampedLimit))
    }

    /// 按更新时间下限查询近 N 天内更新过的线程（用于增量今日/近 7 日消耗统计）
    public func fetchThreadsUpdatedSince(epochSec: Double, limit: Int = 300) -> [CodexThreadRecord] {
        guard let db = try? SQLiteDatabaseHelper.openReadOnly(at: stateDBURL.path) else {
            return []
        }
        defer { sqlite3_close(db) }

        let sql = """
            SELECT id, name, title, cwd, model, reasoning_effort, tokens_used,
                   COALESCE(updated_at_ms / 1000.0, updated_at) AS upd, rollout_path
            FROM threads
            WHERE archived = 0 AND updated_at >= ?
            ORDER BY updated_at DESC
            LIMIT ?
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return []
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(epochSec))
        sqlite3_bind_int64(validStmt, 2, sqlite3_int64(max(1, limit)))
        return readThreadRows(from: validStmt)
    }

    /// 零权限只读读取 ChatGPT (Codex) 的外观主题配置
    public func readThemeSnapshot() -> AntigravityThemeSnapshot {
        let stamp = readDBStamp(for: globalStateDBURL)
        let cached: AntigravityThemeSnapshot? = lock.withLock { state in
            guard state.themeStamp == stamp else { return nil }
            return state.themeSnapshot
        }
        if let cached {
            return cached
        }

        let loaded = queryThemeFromGlobalStateDB()
        lock.withLock { state in
            state.themeStamp = stamp
            state.themeSnapshot = loaded
        }
        return loaded
    }

    /// 结合窗口标题与输入框 AX 实时线索，从最近线程中精准解析当前窗口对应的会话
    public static func resolveActiveThread(
        windowTitle: String?,
        liveHints: CodexComposerLiveHints?,
        recentThreads: [CodexThreadRecord],
        nowSec: Double = Date().timeIntervalSince1970
    ) -> CodexThreadResolution {
        let normalizedTitle = normalizeTitle(windowTitle)
        let hasContextBadge = liveHints?.contextUsagePercent != nil
        let isGenerating = liveHints?.isGenerating == true

        if normalizedTitle.isEmpty || blankWindowTitles.contains(normalizedTitle.lowercased()) {
            if !hasContextBadge && !isGenerating {
                return CodexThreadResolution(thread: nil, matchedByWindowTitle: false, isBlankNewConversation: true)
            }
            if let fresh = recentThreads.first(where: { (nowSec - $0.updatedAtSec) <= 30.0 }) {
                return CodexThreadResolution(thread: fresh, matchedByWindowTitle: false, isBlankNewConversation: false)
            }
            return CodexThreadResolution(thread: nil, matchedByWindowTitle: false, isBlankNewConversation: !isGenerating)
        }

        // 1. 优先精确匹配短标题 `name`
        if let exact = recentThreads.first(where: { normalizeTitle($0.name) == normalizedTitle }) {
            return CodexThreadResolution(thread: exact, matchedByWindowTitle: true, isBlankNewConversation: false)
        }
        let lowerTitle = normalizedTitle.lowercased()
        // 2. 忽略大小写匹配 `name` 或 `displayTitle`
        if let ciMatch = recentThreads.first(where: {
            normalizeTitle($0.name).lowercased() == lowerTitle
                || normalizeTitle($0.displayTitle).lowercased() == lowerTitle
        }) {
            return CodexThreadResolution(thread: ciMatch, matchedByWindowTitle: true, isBlankNewConversation: false)
        }
        // 3. 前缀/包含模糊匹配（兼容标题被窗口截断带省略号）
        let strippedEllipsis = lowerTitle
            .replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if strippedEllipsis.count >= 4,
           let fuzzy = recentThreads.first(where: { record in
               let nameL = normalizeTitle(record.name).lowercased()
               let titleL = normalizeTitle(record.displayTitle).lowercased()
               return (!nameL.isEmpty && (nameL.hasPrefix(strippedEllipsis) || strippedEllipsis.hasPrefix(nameL)))
                   || (!titleL.isEmpty && (titleL.hasPrefix(strippedEllipsis) || strippedEllipsis.hasPrefix(titleL)))
           }) {
            return CodexThreadResolution(thread: fuzzy, matchedByWindowTitle: true, isBlankNewConversation: false)
        }

        // 4. 刚发首条消息尚未同步标题时，仅在存在上下文标识或正在生成且有极新更新线程时安全回退
        if hasContextBadge || isGenerating,
           let fresh = recentThreads.first(where: { (nowSec - $0.updatedAtSec) <= 20.0 }) {
            return CodexThreadResolution(thread: fresh, matchedByWindowTitle: false, isBlankNewConversation: false)
        }
        return CodexThreadResolution(thread: nil, matchedByWindowTitle: false, isBlankNewConversation: !hasContextBadge && !isGenerating)
    }

    /// 解析 `appearance-analytics-snapshots-v1` JSON 中的主题配置模式
    public static func parseAppearanceMode(from rawValue: String) -> AntigravityThemePreference {
        let lower = rawValue.lowercased()
        if lower.contains("appearance_mode_dark") || lower.contains("\"dark\"") {
            return .dark
        }
        if lower.contains("appearance_mode_light") || lower.contains("\"light\"") {
            return .light
        }
        if lower.contains("appearance_mode_system") || lower.contains("\"system\"") {
            return .inheritSystem
        }
        return .unknown
    }
}

extension CodexStateSQLiteReader {
    static func isBlankWindowTitle(_ raw: String?) -> Bool {
        let normalized = normalizeTitle(raw)
        return normalized.isEmpty || blankWindowTitles.contains(normalized.lowercased())
    }

    static func normalizeTitle(_ raw: String?) -> String {
        guard let raw else { return "" }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func readDBStamp(for url: URL) -> DBStamp {
        DBStamp(
            main: SQLiteDatabaseHelper.fileStamp(atPath: url.path),
            wal: SQLiteDatabaseHelper.fileStamp(atPath: "\(url.path)-wal")
        )
    }

    func queryThreadsFromDisk(limit: Int) -> [CodexThreadRecord] {
        guard let db = try? SQLiteDatabaseHelper.openReadOnly(at: stateDBURL.path) else {
            return []
        }
        defer { sqlite3_close(db) }

        let sql = """
            SELECT id, name, title, cwd, model, reasoning_effort, tokens_used,
                   COALESCE(updated_at_ms / 1000.0, updated_at) AS upd, rollout_path
            FROM threads
            WHERE archived = 0
            ORDER BY updated_at DESC
            LIMIT ?
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return []
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(limit))
        return readThreadRows(from: validStmt)
    }

    func readThreadRows(from stmt: OpaquePointer) -> [CodexThreadRecord] {
        var rows: [CodexThreadRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = SQLiteDatabaseHelper.readTextColumn(stmt, index: 0), !id.isEmpty else {
                continue
            }
            let name = SQLiteDatabaseHelper.readTextColumn(stmt, index: 1)
            let title = SQLiteDatabaseHelper.readTextColumn(stmt, index: 2) ?? ""
            let cwd = SQLiteDatabaseHelper.readTextColumn(stmt, index: 3) ?? ""
            let model = SQLiteDatabaseHelper.readTextColumn(stmt, index: 4)
            let effort = SQLiteDatabaseHelper.readTextColumn(stmt, index: 5)
            let tokensUsed = max(0, Int(sqlite3_column_int64(stmt, 6)))
            let updatedAt = sqlite3_column_double(stmt, 7)
            let rolloutPath = SQLiteDatabaseHelper.readTextColumn(stmt, index: 8) ?? ""
            rows.append(
                CodexThreadRecord(
                    id: id,
                    name: name,
                    title: title,
                    cwd: cwd,
                    model: model,
                    reasoningEffort: effort,
                    tokensUsed: tokensUsed,
                    updatedAtSec: updatedAt,
                    rolloutPath: rolloutPath
                )
            )
        }
        return rows
    }

    func queryThemeFromGlobalStateDB() -> AntigravityThemeSnapshot {
        guard let db = try? SQLiteDatabaseHelper.openReadOnly(at: globalStateDBURL.path) else {
            return .unavailable
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT value FROM settings WHERE key = 'appearance-analytics-snapshots-v1' LIMIT 1"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return .unavailable
        }
        defer { sqlite3_finalize(validStmt) }
        guard sqlite3_step(validStmt) == SQLITE_ROW,
              let raw = SQLiteDatabaseHelper.readTextColumn(validStmt, index: 0),
              !raw.isEmpty else {
            return .unavailable
        }
        return AntigravityThemeSnapshot(
            themeMode: Self.parseAppearanceMode(from: raw),
            surfaceBackgroundLuminance: nil
        )
    }
}
