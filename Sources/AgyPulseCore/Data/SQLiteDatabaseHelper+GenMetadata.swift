import Foundation
import SQLite3

/// `gen_metadata` 单行只读查询辅助（独立文件避免阻塞主步骤读取与超出文件行数限制）
extension SQLiteDatabaseHelper {
    /// 查询会话库中 `gen_metadata` 的最大序号；表不存在或空表安全返回 nil
    static func queryLatestGenMetadataIdx(db: OpaquePointer) -> Int? {
        let sql = "SELECT MAX(idx) FROM gen_metadata"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return nil
        }
        defer { sqlite3_finalize(validStmt) }
        guard sqlite3_step(validStmt) == SQLITE_ROW,
              sqlite3_column_type(validStmt, 0) != SQLITE_NULL else {
            return nil
        }
        return Int(sqlite3_column_int64(validStmt, 0))
    }

    /// 按主键精确读取单行 `gen_metadata.data` 二进制载荷
    static func queryGenMetadataRow(db: OpaquePointer, idx: Int) -> Data? {
        let sql = "SELECT data FROM gen_metadata WHERE idx = ? LIMIT 1"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return nil
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, Int64(idx))
        guard sqlite3_step(validStmt) == SQLITE_ROW else {
            return nil
        }
        return readBlobColumn(validStmt, index: 0)
    }

    /// 仅当 `gen_metadata` 最大序号变化时读取并流式汇总，解析完毕立即释放原始 BLOB
    static func resolveLatestContextComposition(
        db: OpaquePointer,
        cachedIdx: inout Int,
        cachedSnapshot: inout ContextCompositionSnapshot?
    ) -> (snapshot: ContextCompositionSnapshot?, parsedLargeBlob: Bool) {
        guard let latestIdx = queryLatestGenMetadataIdx(db: db) else {
            cachedIdx = -1
            cachedSnapshot = nil
            return (nil, false)
        }
        if latestIdx == cachedIdx {
            return (cachedSnapshot, false)
        }

        var parsedLargeBlob = false
        let parsed: ContextCompositionSnapshot? = autoreleasepool {
            guard let blob = queryGenMetadataRow(db: db, idx: latestIdx) else {
                return nil
            }
            if blob.count > 262_144 {
                parsedLargeBlob = true
            }
            return ContextCompositionParser.parseGenMetadata(idx: latestIdx, data: blob)
        }
        cachedIdx = latestIdx
        cachedSnapshot = parsed
        return (parsed, parsedLargeBlob)
    }
}
