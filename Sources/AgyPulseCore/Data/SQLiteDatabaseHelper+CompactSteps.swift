import Foundation
import SQLite3

/// 增量扫描到的上下文压缩步骤批次（仅保留成功落盘 `status = 3` 的轻量快照）
struct CompactStepBatch {
    let terminalCompacts: [CompactStepEntry]
    let maxTerminalIdx: Int
}

/// SQLiteDatabaseHelper 的 `step_type = 23` 上下文压缩步骤增量查询扩展
extension SQLiteDatabaseHelper {
    /// 增量扫描 `idx > afterIdx` 的压缩步骤（仅推进连续终态游标，运行中步骤待落盘后下次捕获）
    static func queryCompactSteps(
        db: OpaquePointer,
        afterIdx: Int,
        modelCatalog: ModelCatalog
    ) throws -> CompactStepBatch {
        let sql = "SELECT idx, status, metadata, step_payload FROM steps "
            + "WHERE step_type = 23 AND idx > ? ORDER BY idx ASC"
        var stmt: OpaquePointer?
        let prepRc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepRc == SQLITE_OK, let validStmt = stmt else {
            throw SQLiteReaderError.prepareFailed(code: prepRc)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(afterIdx))

        var terminalCompacts: [CompactStepEntry] = []
        var maxTerminalIdx = afterIdx
        var canAdvanceMaxTerminal = true

        while true {
            let rc = sqlite3_step(validStmt)
            if rc == SQLITE_ROW {
                autoreleasepool {
                    let idx = Int(sqlite3_column_int64(validStmt, 0))
                    let status = Int(sqlite3_column_int64(validStmt, 1))
                    if StepRowParser.isTerminalStatus(status) {
                        if status == 3 {
                            let metadata = readBlobColumn(validStmt, index: 2)
                            let payload = readBlobColumn(validStmt, index: 3)
                            terminalCompacts.append(
                                StepRowParser.parseCompactStepRow(
                                    idx: idx,
                                    metadata: metadata,
                                    payload: payload,
                                    modelCatalog: modelCatalog
                                )
                            )
                        }
                        if canAdvanceMaxTerminal {
                            maxTerminalIdx = idx
                        }
                    } else {
                        canAdvanceMaxTerminal = false
                    }
                }
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteReaderError.stepFailed(code: rc)
            }
        }
        return CompactStepBatch(
            terminalCompacts: terminalCompacts,
            maxTerminalIdx: maxTerminalIdx
        )
    }
}
