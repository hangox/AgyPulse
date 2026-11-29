import Foundation
import SQLite3

/// `conversation_summaries.db` 中的单会话全局运行态与新鲜度锚点
struct ConversationSummaryRunStatus: Equatable, Sendable {
    let status: String
    let notFullyIdle: Bool
    let killed: Bool
    let stepCount: Int
    let lastModifiedSec: Double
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

        let sql = "SELECT conversation_id, status, not_fully_idle, killed, step_count, last_modified_time "
            + "FROM conversation_summaries"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return [:]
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

            statuses[convId] = ConversationSummaryRunStatus(
                status: status,
                notFullyIdle: notFullyIdle,
                killed: killed,
                stepCount: stepCount,
                lastModifiedSec: lastModifiedSec
            )
        }
        return statuses
    }
}
