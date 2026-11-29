import Foundation
import SQLite3

/// 增量扫描到的编排阶段事件与用户输入批结果（终态、未决瞬态及连续终态游标）
struct OrchestratorEventBatch {
    let terminalEvents: [OrchestratorPhaseEvent]
    let transientEvents: [OrchestratorPhaseEvent]
    let terminalUserInputs: [UserInputEntry]
    let transientUserInputs: [UserInputEntry]
    let maxTerminalIdx: Int
}

/// SQLiteDatabaseHelper 的编排事件增量查询与 gen_metadata 兜底模型名扩展
extension SQLiteDatabaseHelper {
    /// 查询会话 steps 表中的最大步骤序号（空表返回 -1，用于回滚重置校验）
    static func queryLatestStepIdx(db: OpaquePointer) throws -> Int {
        let sql = "SELECT MAX(idx) FROM steps"
        var stmt: OpaquePointer?
        let prepRc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepRc == SQLITE_OK, let validStmt = stmt else {
            throw SQLiteReaderError.prepareFailed(code: prepRc)
        }
        defer { sqlite3_finalize(validStmt) }

        let stepRc = sqlite3_step(validStmt)
        if stepRc == SQLITE_ROW {
            return sqlite3_column_type(validStmt, 0) == SQLITE_NULL
                ? -1
                : Int(sqlite3_column_int64(validStmt, 0))
        }
        if stepRc == SQLITE_DONE { return -1 }
        throw SQLiteReaderError.stepFailed(code: stepRc)
    }

    /// 增量扫描 idx > afterIdx 的编排事件与用户输入（step_type = 14 用户输入与 step_type = 101 阶段交接），仅推进连续终态游标
    static func queryOrchestratorEvents(
        db: OpaquePointer,
        afterIdx: Int
    ) throws -> OrchestratorEventBatch {
        let sql = "SELECT idx, step_type, status, metadata, step_payload FROM steps "
            + "WHERE step_type IN (14, 101) AND idx > ? ORDER BY idx ASC"
        var stmt: OpaquePointer?
        let prepRc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepRc == SQLITE_OK, let validStmt = stmt else {
            throw SQLiteReaderError.prepareFailed(code: prepRc)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(afterIdx))

        var acc = OrchestratorScanAccumulator(maxTerminalIdx: afterIdx)
        while true {
            let rc = sqlite3_step(validStmt)
            if rc == SQLITE_ROW {
                autoreleasepool {
                    acc.consumeRow(stmt: validStmt)
                }
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteReaderError.stepFailed(code: rc)
            }
        }
        return acc.buildBatch()
    }

    /// 容错读取 gen_metadata 表中服务端下发的 modelId 与可读名称映射（无此表或为空时返回空字典）
    static func queryGenMetadataModelLabels(db: OpaquePointer) -> [Int: String] {
        let sql = "SELECT data FROM gen_metadata ORDER BY idx DESC LIMIT 64"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return [:]
        }
        defer { sqlite3_finalize(validStmt) }

        var labels: [Int: String] = [:]
        while sqlite3_step(validStmt) == SQLITE_ROW {
            autoreleasepool {
                guard let blob = readBlobColumn(validStmt, index: 0),
                      !blob.isEmpty,
                      let info = ProtobufWireDecoder.decode(blob).getSubmessage(1) else {
                    return
                }
                let modelId = info.getVarint(3)
                let label = ModelCatalog.shortenLabel(info.getString(21))
                if modelId > 0, !label.isEmpty, labels[modelId] == nil {
                    labels[modelId] = label
                }
            }
        }
        return labels
    }
}

private struct OrchestratorScanAccumulator {
    var terminalEvents: [OrchestratorPhaseEvent] = []
    var transientEvents: [OrchestratorPhaseEvent] = []
    var terminalUserInputs: [UserInputEntry] = []
    var transientUserInputs: [UserInputEntry] = []
    var maxTerminalIdx: Int
    var canAdvanceMaxTerminal = true

    mutating func consumeRow(stmt: OpaquePointer) {
        let idx = Int(sqlite3_column_int64(stmt, 0))
        let stepType = Int(sqlite3_column_int64(stmt, 1))
        let status = Int(sqlite3_column_int64(stmt, 2))
        let metadata = stepType == 14 ? SQLiteDatabaseHelper.readBlobColumn(stmt, index: 3) : nil
        let payload = SQLiteDatabaseHelper.readBlobColumn(stmt, index: 4)
        let event = StepRowParser.parseOrchestratorEvent(idx: idx, stepType: stepType, payload: payload)
        let userInput = stepType == 14
            ? StepRowParser.parseUserInputRow(idx: idx, metadata: metadata, payload: payload)
            : nil

        if StepRowParser.isTerminalStatus(status) && canAdvanceMaxTerminal {
            maxTerminalIdx = idx
            if let event { terminalEvents.append(event) }
            if let userInput { terminalUserInputs.append(userInput) }
        } else {
            canAdvanceMaxTerminal = false
            if let event { transientEvents.append(event) }
            if let userInput { transientUserInputs.append(userInput) }
        }
    }

    func buildBatch() -> OrchestratorEventBatch {
        OrchestratorEventBatch(
            terminalEvents: terminalEvents,
            transientEvents: transientEvents,
            terminalUserInputs: terminalUserInputs,
            transientUserInputs: transientUserInputs,
            maxTerminalIdx: maxTerminalIdx
        )
    }
}
