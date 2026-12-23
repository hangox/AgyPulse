import Foundation
import SQLite3

/// 增量扫描到的步骤毫秒级时间锚点批次（仅读轻量子集字段，不解包 step_payload）
struct StepTimingAnchorBatch {
    let terminalAnchors: [SessionStepTimingAnchor]
    let transientAnchors: [SessionStepTimingAnchor]
    let maxTerminalIdx: Int
    let completedAfterGap: [Int: SessionStepTimingAnchor]
}

/// SQLiteDatabaseHelper 的轻量步骤时间锚点增量查询扩展
extension SQLiteDatabaseHelper {
    /// 增量读取 `idx > afterIdx` 的步骤毫秒时间戳与工具动作摘要，仅推进连续终态游标
    static func queryStepTimingAnchors(
        db: OpaquePointer,
        afterIdx: Int,
        previous: [Int: SessionStepTimingAnchor] = [:]
    ) throws -> StepTimingAnchorBatch {
        let sql = "SELECT idx, step_type, status, metadata FROM steps WHERE idx > ? ORDER BY idx ASC"
        var stmt: OpaquePointer?
        let prepRc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepRc == SQLITE_OK, let validStmt = stmt else {
            throw SQLiteReaderError.prepareFailed(code: prepRc)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(afterIdx))

        var acc = TimingAnchorScanAccumulator(maxTerminalIdx: afterIdx, previous: previous)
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
}

private struct TimingAnchorScanAccumulator {
    var terminalAnchors: [SessionStepTimingAnchor] = []
    var transientAnchors: [SessionStepTimingAnchor] = []
    var maxTerminalIdx: Int
    var canAdvanceMaxTerminal = true
    let previous: [Int: SessionStepTimingAnchor]
    var completedAfterGap: [Int: SessionStepTimingAnchor] = [:]

    mutating func consumeRow(stmt: OpaquePointer) {
        let idx = Int(sqlite3_column_int64(stmt, 0))
        let stepType = Int(sqlite3_column_int64(stmt, 1))
        let status = Int(sqlite3_column_int64(stmt, 2))
        // 早期步骤可能迟迟不结束。保留连续游标，同时复用缺口之后已完结的轻量摘要。
        let terminal = StepRowParser.isTerminalStatus(status)
        let anchor: SessionStepTimingAnchor?
        if terminal, let cached = previous[idx], cached.stepType == stepType {
            anchor = cached
        } else {
            let data = SQLiteDatabaseHelper.readBlobColumn(stmt, index: 3)
            anchor = Self.parseAnchor(idx: idx, stepType: stepType, metadata: data)
        }
        if terminal && canAdvanceMaxTerminal {
            maxTerminalIdx = idx
            if let anchor {
                terminalAnchors.append(anchor)
            }
        } else {
            canAdvanceMaxTerminal = false
            if let anchor {
                if terminal { completedAfterGap[idx] = anchor }
                transientAnchors.append(anchor)
            }
        }
    }

    func buildBatch() -> StepTimingAnchorBatch {
        StepTimingAnchorBatch(
            terminalAnchors: terminalAnchors,
            transientAnchors: transientAnchors,
            maxTerminalIdx: maxTerminalIdx,
            completedAfterGap: completedAfterGap
        )
    }

    static func parseAnchor(
        idx: Int,
        stepType: Int,
        metadata: Data?
    ) -> SessionStepTimingAnchor? {
        guard let metadata, !metadata.isEmpty else { return nil }
        let meta = ProtobufWireDecoder.decode(metadata)
        let createdAtSec = ProtobufWireDecoder.parseTimestamp(from: meta.getData(1))
        let exec32 = ProtobufWireDecoder.parseTimestamp(from: meta.getData(32))
        let exec6 = ProtobufWireDecoder.parseTimestamp(from: meta.getData(6))
        let execStartSec = exec32 > 0 ? exec32 : exec6
        let completedAtSec = ProtobufWireDecoder.parseTimestamp(from: meta.getData(8))

        guard createdAtSec > 0 || execStartSec > 0 || completedAtSec > 0 else {
            return nil
        }

        var actionBadge: String?
        var actionSummary: String?
        if stepType == 132, let toolData = meta.getData(4), !toolData.isEmpty {
            let toolMap = ProtobufWireDecoder.decode(toolData)
            let toolName = toolMap.getString(2)
            let rawArgs = toolMap.getString(3)
            if !toolName.isEmpty {
                let action = ToolActionFormatter.formatToolAction(toolName: toolName, rawArgs: rawArgs)
                actionBadge = action.badge
                let isDefaultCmd = action.text == "执行终端命令" || action.text == "Run command"
                let candidate = (action.kind == .cmd && isDefaultCmd && !action.detail.isEmpty)
                    ? action.detail
                    : action.text
                let fallback = candidate.isEmpty ? action.detail : candidate
                let compact = ToolActionFormatter.collapseSingleLine(fallback, maxLen: 96)
                if !compact.isEmpty {
                    actionSummary = compact
                }
            }
        }

        return SessionStepTimingAnchor(
            idx: idx,
            stepType: stepType,
            createdAtSec: createdAtSec,
            execStartSec: execStartSec,
            completedAtSec: completedAtSec,
            actionBadge: actionBadge,
            actionSummary: actionSummary
        )
    }
}

extension ConversationSQLiteReader {
    /// 返回指定会话缓存中的轻量级步骤毫秒时间锚点（按 idx 升序）
    public func stepTimingAnchors(for conversationId: String) -> [SessionStepTimingAnchor] {
        cacheLock.withLock { $0.entries[conversationId]?.sortedTimingAnchors ?? [] }
    }

    func resetIncrementalCachesIfNeeded(
        shouldReset: Bool,
        latestAnyIdx: Int,
        working: inout CachedConversationEntry
    ) {
        if shouldReset {
            working.doneSteps.removeAll()
            working.maxDoneIdx = -1
        }
        if shouldReset || latestAnyIdx < working.maxOrchestratorIdx {
            working.orchestratorEvents.removeAll()
            working.doneUserInputs.removeAll()
            working.maxOrchestratorIdx = -1
        }
        if shouldReset || latestAnyIdx < working.maxCompactIdx {
            working.doneCompactSteps.removeAll()
            working.maxCompactIdx = -1
        }
    }

    func queryAndMergeTimingAnchors(
        db: OpaquePointer,
        working: inout CachedConversationEntry,
        shouldReset: Bool,
        latestAnyIdx: Int
    ) throws {
        if shouldReset || latestAnyIdx < working.maxTimingAnchorIdx {
            working.sortedTimingAnchors.removeAll()
            working.completedAfterGap.removeAll()
            working.maxTimingAnchorIdx = -1
        }
        let timingBatch = try SQLiteDatabaseHelper.queryStepTimingAnchors(
            db: db, afterIdx: working.maxTimingAnchorIdx, previous: working.completedAfterGap
        )
        // SQL 已按 idx 升序返回，旧的稳定前缀保留，后缀整体替换，避免主线程每次合并并排序。
        let boundary = working.maxTimingAnchorIdx
        if let first = working.sortedTimingAnchors.firstIndex(where: { $0.idx > boundary }) {
            working.sortedTimingAnchors.removeSubrange(first...)
        }
        working.sortedTimingAnchors.append(contentsOf: timingBatch.terminalAnchors)
        working.sortedTimingAnchors.append(contentsOf: timingBatch.transientAnchors)
        working.completedAfterGap = timingBatch.completedAfterGap
        working.maxTimingAnchorIdx = timingBatch.maxTerminalIdx
    }
}
