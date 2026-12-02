import Foundation
import SQLite3

/// SQLiteDatabaseHelper 的 WAL 无 `-shm` 只读降级扩展（仅在无 `-shm` 且无非空 `-wal` 时安全启用 `immutable=1`）
extension SQLiteDatabaseHelper {
    /// 构建带 RFC3986 路径编码的 SQLite `immutable=1` 只读 URI
    static func immutableURIString(forPath path: String) -> String {
        URL(fileURLWithPath: path, isDirectory: false).absoluteString + "?immutable=1"
    }

    /// 严格守卫：仅当磁盘不存在 `-shm` 且不存在非空 `-wal`（`-wal` 不存在或大小为 0）时才允许降级 `immutable=1`
    static func canSafelyUseImmutableFallback(dbPath: String) -> Bool {
        if FileManager.default.fileExists(atPath: "\(dbPath)-shm") {
            return false
        }
        if let walStamp = fileStamp(atPath: "\(dbPath)-wal"), walStamp.size > 0 {
            return false
        }
        return true
    }

    /// 检查 `-shm` 缺失时是否因 WAL 无伴随共享内存而触发 `SQLITE_CANTOPEN (14)`，必要时安全切换至 `immutable=1` 句柄
    static func resolveReadableHandleIfNeeded(
        _ db: OpaquePointer,
        path: String,
        busyTimeoutMs: Int32
    ) throws -> OpaquePointer {
        guard !FileManager.default.fileExists(atPath: "\(path)-shm") else {
            return db
        }

        var probeStmt: OpaquePointer?
        let probeRc = sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master LIMIT 1", -1, &probeStmt, nil)
        if let validProbeStmt = probeStmt {
            sqlite3_finalize(validProbeStmt)
        }
        guard probeRc == SQLITE_CANTOPEN,
              canSafelyUseImmutableFallback(dbPath: path) else {
            return db
        }

        sqlite3_close(db)
        return try openImmutableReadOnly(at: path, busyTimeoutMs: busyTimeoutMs)
    }

    /// 使用 `SQLITE_OPEN_URI` + `?immutable=1` 以纯只读模式打开无 `-wal`/`-shm` 的静态 WAL 数据库
    static func openImmutableReadOnly(
        at path: String,
        busyTimeoutMs: Int32 = ConversationSQLiteReader.busyTimeoutMs
    ) throws -> OpaquePointer {
        let uriString = immutableURIString(forPath: path)
        var dbHandle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI
        let rc = sqlite3_open_v2(uriString, &dbHandle, flags, nil)
        guard rc == SQLITE_OK, let validDb = dbHandle else {
            if let validDb = dbHandle {
                sqlite3_close(validDb)
            }
            throw SQLiteReaderError.openFailed(code: rc)
        }
        configureReadOnlyPragmas(validDb, busyTimeoutMs: busyTimeoutMs)
        return validDb
    }

    /// 统一配置只读连接超时与内存占用 Pragma
    static func configureReadOnlyPragmas(_ db: OpaquePointer, busyTimeoutMs: Int32) {
        sqlite3_busy_timeout(db, busyTimeoutMs)
        sqlite3_exec(
            db,
            "PRAGMA cache_size = -128; PRAGMA mmap_size = 0; PRAGMA temp_store = MEMORY;",
            nil,
            nil,
            nil
        )
    }
}
