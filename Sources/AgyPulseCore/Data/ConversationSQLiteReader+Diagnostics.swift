import Foundation
import os
import SQLite3

/// ConversationSQLiteReader 数据库读取异常诊断日志与 WAL 无 `-shm` 二次安全重试扩展
extension ConversationSQLiteReader {
    private static let diagnosticLogger = Logger(
        subsystem: "com.hangox.AgyPulse",
        category: "ConversationSQLiteReader"
    )

    /// 按是否强制启用 `immutable=1` 打开会话数据库只读连接
    func openDatabaseHandle(dbPath: String, forceImmutable: Bool) throws -> OpaquePointer {
        forceImmutable
            ? try SQLiteDatabaseHelper.openImmutableReadOnly(at: dbPath)
            : try SQLiteDatabaseHelper.openReadOnly(at: dbPath)
    }

    /// 增量解析指定会话，遇到 WAL 无 `-shm` 引起的 `SQLITE_CANTOPEN (14)` 时尝试 `immutable=1` 安全重试，失败则记录诊断日志并安全回退
    func executeSnapshotStreamOrFallback(
        request: SnapshotStreamRequest,
        initialEntry: CachedConversationEntry,
        emptyResult: ConversationStatsSnapshot
    ) -> ConversationStatsSnapshot {
        do {
            return try streamAndBuildSnapshot(request: request, initialEntry: initialEntry)
        } catch {
            if shouldRetryWithImmutableFallback(error: error, dbPath: request.dbPath) {
                do {
                    return try streamAndBuildSnapshot(
                        request: request,
                        initialEntry: initialEntry,
                        forceImmutable: true
                    )
                } catch {
                    logSnapshotReadFailure(
                        conversationId: request.conversationId,
                        dbPath: request.dbPath,
                        error: error
                    )
                }
            } else {
                logSnapshotReadFailure(
                    conversationId: request.conversationId,
                    dbPath: request.dbPath,
                    error: error
                )
            }
            guard !initialEntry.lastAllSteps.isEmpty else { return emptyResult }
            return StepRowParser.buildStatsSnapshot(
                conversationId: request.conversationId,
                allSteps: initialEntry.lastAllSteps,
                allUserInputs: initialEntry.lastAllUserInputs,
                allCompactSteps: initialEntry.lastAllCompactSteps,
                liveActivity: initialEntry.lastLiveActivity,
                options: request.sliceOptions,
                orchestrator: initialEntry.lastOrchestrator,
                compactCount: initialEntry.lastCompactCount,
                lastCompactDurationSec: initialEntry.lastCompactDurationSec,
                contextComposition: initialEntry.lastContextComposition
            )
        }
    }

    /// 判断捕获到的错误是否为 `SQLITE_CANTOPEN (14)` 且磁盘满足安全降级 `immutable=1` 守卫条件
    func shouldRetryWithImmutableFallback(error: Error, dbPath: String) -> Bool {
        guard let readerError = error as? SQLiteReaderError else {
            return false
        }
        let code: Int32
        switch readerError {
        case .openFailed(let errCode), .prepareFailed(let errCode), .stepFailed(let errCode):
            code = errCode
        }
        guard code == SQLITE_CANTOPEN else {
            return false
        }
        return SQLiteDatabaseHelper.canSafelyUseImmutableFallback(dbPath: dbPath)
    }

    /// 记录 SQLite 读取失败降级诊断日志（含错误码与 `-wal`/`-shm` 磁盘状态，便于定位现场读取异常）
    func logSnapshotReadFailure(conversationId: String, dbPath: String, error: Error) {
        let errorDesc = describeSQLiteError(error)
        let walPath = "\(dbPath)-wal"
        let shmPath = "\(dbPath)-shm"
        let walExists = FileManager.default.fileExists(atPath: walPath)
        let shmExists = FileManager.default.fileExists(atPath: shmPath)
        let walSize = SQLiteDatabaseHelper.fileStamp(atPath: walPath)?.size ?? -1
        Self.diagnosticLogger.warning(
            """
            读取会话数据库失败并触发快照回退：convId=\(conversationId, privacy: .public), \
            error=\(errorDesc, privacy: .public), walExists=\(walExists), \
            walSize=\(walSize), shmExists=\(shmExists)
            """
        )
    }

    private func describeSQLiteError(_ error: Error) -> String {
        guard let readerError = error as? SQLiteReaderError else {
            return String(describing: error)
        }
        switch readerError {
        case .openFailed(let code):
            return "openFailed(code=\(code))"
        case .prepareFailed(let code):
            return "prepareFailed(code=\(code))"
        case .stepFailed(let code):
            return "stepFailed(code=\(code))"
        }
    }
}
