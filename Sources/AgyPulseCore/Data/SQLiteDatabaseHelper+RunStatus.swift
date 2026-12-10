import Foundation
import SQLite3

/// `conversation_summaries.db` 中的单会话全局运行态与新鲜度锚点
public struct ConversationSummaryRunStatus: Equatable, Sendable {
    public let status: String
    public let notFullyIdle: Bool
    public let killed: Bool
    public let stepCount: Int
    public let lastModifiedSec: Double
    public let parentConversationId: String
    public let agentName: String
    public let nestingDepth: Int

    public init(
        status: String,
        notFullyIdle: Bool,
        killed: Bool,
        stepCount: Int,
        lastModifiedSec: Double,
        parentConversationId: String = "",
        agentName: String = "",
        nestingDepth: Int = 0
    ) {
        self.status = status
        self.notFullyIdle = notFullyIdle
        self.killed = killed
        self.stepCount = stepCount
        self.lastModifiedSec = lastModifiedSec
        self.parentConversationId = parentConversationId
        self.agentName = agentName
        self.nestingDepth = nestingDepth
    }
}

extension SQLiteDatabaseHelper {
    /// 读取 `conversation_summaries.db` 中的全部会话运行态（兼容旧表结构或缺失文件，失败静默返回空字典）
    static func readSummaryRunStatuses(in antigravityDir: URL) -> [String: ConversationSummaryRunStatus] {
        let summaryURL = antigravityDir.appendingPathComponent("conversation_summaries.db")
        guard FileManager.default.fileExists(atPath: summaryURL.path),
              let db = try? openReadOnly(at: summaryURL.path) else {
            return [:]
        }
        defer { sqlite3_close(db) }

        let extendedSQL = "SELECT conversation_id, status, not_fully_idle, killed, step_count, "
            + "last_modified_time, parent_conversation_id, agent_name, nesting_depth "
            + "FROM conversation_summaries"
        if let statuses = executeSummaryRunStatusQuery(db: db, sql: extendedSQL, hasHierarchyColumns: true) {
            return statuses
        }

        let legacySQL = "SELECT conversation_id, status, not_fully_idle, killed, step_count, last_modified_time "
            + "FROM conversation_summaries"
        return executeSummaryRunStatusQuery(db: db, sql: legacySQL, hasHierarchyColumns: false) ?? [:]
    }

    private static func executeSummaryRunStatusQuery(
        db: OpaquePointer,
        sql: String,
        hasHierarchyColumns: Bool
    ) -> [String: ConversationSummaryRunStatus]? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return nil
        }
        defer { sqlite3_finalize(validStmt) }

        var statuses: [String: ConversationSummaryRunStatus] = [:]
        while sqlite3_step(validStmt) == SQLITE_ROW {
            guard let convId = readTextColumn(validStmt, index: 0), !convId.isEmpty else {
                continue
            }
            let status = readTextColumn(validStmt, index: 1) ?? ""
            let notFullyIdle = sqlite3_column_int64(validStmt, 2) != 0
            let killed = sqlite3_column_int64(validStmt, 3) != 0
            let stepCount = Int(sqlite3_column_int64(validStmt, 4))
            let lastModifiedRaw = readTextColumn(validStmt, index: 5) ?? ""
            let lastModifiedSec = TelemetryCopyFormatter.parseISO8601Date(lastModifiedRaw)?.timeIntervalSince1970 ?? 0
            let parentId = hasHierarchyColumns ? (readTextColumn(validStmt, index: 6) ?? "") : ""
            let agentName = hasHierarchyColumns ? (readTextColumn(validStmt, index: 7) ?? "") : ""
            let depth = hasHierarchyColumns ? Int(sqlite3_column_int64(validStmt, 8)) : 0

            statuses[convId] = ConversationSummaryRunStatus(
                status: status,
                notFullyIdle: notFullyIdle,
                killed: killed,
                stepCount: stepCount,
                lastModifiedSec: lastModifiedSec,
                parentConversationId: parentId,
                agentName: agentName,
                nestingDepth: depth
            )
        }
        return statuses
    }
}
