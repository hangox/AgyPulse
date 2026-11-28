import Darwin
import Foundation
import SQLite3

/// 轻量级 POSIX 文件指纹（纳秒级 mtime + 文件大小 + inode）
struct FileStamp: Equatable, Sendable {
    let mtimeNs: Int64
    let size: Int64
    let inode: UInt64
}

/// SQLite 只读连接与公共元数据表查询工具（供 ConversationSQLiteReader 与 ActiveSessionResolver 共享复用）
enum SQLiteDatabaseHelper {
    /// 以只读 + 无互斥锁模式打开 SQLite 数据库并配置 3000ms busy_timeout
    static func openReadOnly(
        at path: String,
        busyTimeoutMs: Int32 = ConversationSQLiteReader.busyTimeoutMs
    ) throws -> OpaquePointer {
        var dbHandle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        let rc = sqlite3_open_v2(path, &dbHandle, flags, nil)
        guard rc == SQLITE_OK, let validDb = dbHandle else {
            if let validDb = dbHandle {
                sqlite3_close(validDb)
            }
            throw SQLiteReaderError.openFailed(code: rc)
        }
        sqlite3_busy_timeout(validDb, busyTimeoutMs)
        sqlite3_exec(
            validDb,
            "PRAGMA cache_size = -128; PRAGMA mmap_size = 0; PRAGMA temp_store = MEMORY;",
            nil,
            nil,
            nil
        )
        return validDb
    }

    /// 读取 conversation_summaries.db 中的全部会话标题字典
    static func readSummaryTitles(in antigravityDir: URL) -> [String: String] {
        let summaryURL = antigravityDir.appendingPathComponent("conversation_summaries.db")
        guard FileManager.default.fileExists(atPath: summaryURL.path),
              let db = try? openReadOnly(at: summaryURL.path) else {
            return [:]
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT conversation_id, title FROM conversation_summaries"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return [:]
        }
        defer { sqlite3_finalize(validStmt) }

        var titles: [String: String] = [:]
        while sqlite3_step(validStmt) == SQLITE_ROW {
            if let rawId = readTextColumn(validStmt, index: 0),
               let rawTitle = readTextColumn(validStmt, index: 1),
               !rawId.isEmpty,
               !rawTitle.isEmpty {
                titles[rawId] = rawTitle
            }
        }
        return titles
    }

    /// 读取 annotations/*.pbtxt 兜底标题字典（当 summary 库缺少条目时使用）
    static func readAnnotationFallbackTitles(in antigravityDir: URL) -> [String: String] {
        let annDir = antigravityDir.appendingPathComponent("annotations")
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: annDir.path) else {
            return [:]
        }
        var titles: [String: String] = [:]
        for file in files where file.hasSuffix(".pbtxt") {
            autoreleasepool {
                let convId = String(file.dropLast(6))
                let url = annDir.appendingPathComponent(file)
                if let content = try? String(contentsOf: url, encoding: .utf8),
                   let title = PbtxtLexer.extractQuotedField(named: "title", in: content),
                   !title.isEmpty {
                    titles[convId] = title
                }
            }
        }
        return titles
    }

    /// 读取 SQLite 语句指定列的二进制 BLOB
    static func readBlobColumn(_ stmt: OpaquePointer, index: Int32) -> Data? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        let byteCount = Int(sqlite3_column_bytes(stmt, index))
        guard byteCount > 0, let rawPtr = sqlite3_column_blob(stmt, index) else {
            return Data()
        }
        return Data(bytes: rawPtr, count: byteCount)
    }

    /// 读取 SQLite 语句指定列的 UTF-8 文本
    static func readTextColumn(_ stmt: OpaquePointer, index: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cStr)
    }

    /// 按需读取单个 annotations/<id>.pbtxt 兜底标题（零全目录扫描）
    static func readSingleAnnotationTitle(in antigravityDir: URL, conversationId: String) -> String? {
        let url = antigravityDir
            .appendingPathComponent("annotations")
            .appendingPathComponent("\(conversationId).pbtxt")
        guard let content = try? String(contentsOf: url, encoding: .utf8),
              let title = PbtxtLexer.extractQuotedField(named: "title", in: content),
              !title.isEmpty else {
            return nil
        }
        return title
    }

    /// 通过 POSIX fstatat 一次获取纳秒级 mtime、文件大小与 inode（零 ObjC 字典与 getxattr 开销）
    static func fileStamp(atPath path: String) -> FileStamp? {
        var st = Darwin.stat()
        guard fstatat(AT_FDCWD, path, &st, 0) == 0 else {
            return nil
        }
        let mtimeNs = Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
        return FileStamp(mtimeNs: mtimeNs, size: Int64(st.st_size), inode: UInt64(st.st_ino))
    }

    /// 读取文件的修改时间戳（秒）
    static func fileModificationSec(_ url: URL) -> Double {
        var st = Darwin.stat()
        guard fstatat(AT_FDCWD, url.path, &st, 0) == 0 else {
            return 0
        }
        return Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
    }

    /// 查询会话 steps 表中 PLANNER_RESPONSE (step_type = 15) 的总条数与最大序号
    static func queryStepBounds(db: OpaquePointer) throws -> (count: Int, maxIdx: Int) {
        let sql = "SELECT COUNT(*) AS cnt, MAX(idx) AS maxIdx FROM steps WHERE step_type = 15"
        var stmt: OpaquePointer?
        let prepRc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepRc == SQLITE_OK, let validStmt = stmt else {
            throw SQLiteReaderError.prepareFailed(code: prepRc)
        }
        defer { sqlite3_finalize(validStmt) }

        let stepRc = sqlite3_step(validStmt)
        if stepRc == SQLITE_ROW {
            let count = Int(sqlite3_column_int64(validStmt, 0))
            let maxIdx = sqlite3_column_type(validStmt, 1) == SQLITE_NULL
                ? -1
                : Int(sqlite3_column_int64(validStmt, 1))
            return (count, maxIdx)
        }
        if stepRc == SQLITE_DONE { return (0, -1) }
        throw SQLiteReaderError.stepFailed(code: stepRc)
    }

    /// 流式增量遍历 idx > afterIdx 的 PLANNER_RESPONSE 行（逐行释放大体积 BLOB，避免冷启动全量驻留堆内存）
    static func forEachNewPlannerRow(
        db: OpaquePointer,
        afterIdx: Int,
        rowHandler: (RawPlannerRow) -> Void
    ) throws {
        let sql = "SELECT idx, status, metadata, step_payload FROM steps WHERE step_type = 15 AND idx > ? ORDER BY idx ASC"
        var stmt: OpaquePointer?
        let prepRc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepRc == SQLITE_OK, let validStmt = stmt else {
            throw SQLiteReaderError.prepareFailed(code: prepRc)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(afterIdx))

        while true {
            let rc = sqlite3_step(validStmt)
            if rc == SQLITE_ROW {
                autoreleasepool {
                    let row = RawPlannerRow(
                        idx: Int(sqlite3_column_int64(validStmt, 0)),
                        status: Int(sqlite3_column_int64(validStmt, 1)),
                        metadata: readBlobColumn(validStmt, index: 2),
                        stepPayload: readBlobColumn(validStmt, index: 3)
                    )
                    rowHandler(row)
                }
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteReaderError.stepFailed(code: rc)
            }
        }
    }

    /// 拉取最近 6 条步骤状态、轻量元数据及用户输入 /compact 指令标记（读取后立即释放 step_payload，绝不常驻大文本）
    static func queryRecentStatusRows(db: OpaquePointer) throws -> [RawRecentStatusRow] {
        let sql = "SELECT idx, step_type, status, metadata, "
            + "CASE WHEN step_type = 14 THEN step_payload ELSE NULL END "
            + "FROM steps ORDER BY idx DESC LIMIT 6"
        var stmt: OpaquePointer?
        let prepRc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepRc == SQLITE_OK, let validStmt = stmt else {
            throw SQLiteReaderError.prepareFailed(code: prepRc)
        }
        defer { sqlite3_finalize(validStmt) }

        var rows: [RawRecentStatusRow] = []
        while true {
            let rc = sqlite3_step(validStmt)
            if rc == SQLITE_ROW {
                autoreleasepool {
                    let stepType = Int(sqlite3_column_int64(validStmt, 1))
                    let compactPayload = stepType == 14 ? readBlobColumn(validStmt, index: 4) : nil
                    let isManualCompact = StepRowParser.isManualCompactUserInput(payload: compactPayload)
                    rows.append(
                        RawRecentStatusRow(
                            idx: Int(sqlite3_column_int64(validStmt, 0)),
                            stepType: stepType,
                            status: Int(sqlite3_column_int64(validStmt, 2)),
                            metadata: readBlobColumn(validStmt, index: 3),
                            isManualCompactCommand: isManualCompact
                        )
                    )
                }
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteReaderError.stepFailed(code: rc)
            }
        }
        return rows
    }

    /// 将字节数组安全解码为 UTF-8 字符串（优先严格解码，遇到截断多字节序列时做容错降级）
    static func lossyUTF8String(from data: Data) -> String {
        if let exact = String(data: data, encoding: .utf8) {
            return exact
        }
        var cleaned: [UInt8] = []
        cleaned.reserveCapacity(data.count)
        var idx = 0
        let bytes = Array(data)
        while idx < bytes.count {
            let b0 = bytes[idx]
            if b0 < 0x80 {
                cleaned.append(b0)
                idx += 1
            } else if (0xC2 ... 0xDF).contains(b0), idx + 1 < bytes.count,
                      (bytes[idx + 1] & 0xC0) == 0x80 {
                cleaned.append(contentsOf: bytes[idx ... idx + 1])
                idx += 2
            } else if (0xE0 ... 0xEF).contains(b0), idx + 2 < bytes.count,
                      (bytes[idx + 1] & 0xC0) == 0x80, (bytes[idx + 2] & 0xC0) == 0x80 {
                cleaned.append(contentsOf: bytes[idx ... idx + 2])
                idx += 3
            } else if (0xF0 ... 0xF4).contains(b0), idx + 3 < bytes.count,
                      (bytes[idx + 1] & 0xC0) == 0x80, (bytes[idx + 2] & 0xC0) == 0x80,
                      (bytes[idx + 3] & 0xC0) == 0x80 {
                cleaned.append(contentsOf: bytes[idx ... idx + 3])
                idx += 4
            } else {
                // 跳过损坏的单字节，写入 UTF-8 U+FFFD 替换符
                cleaned.append(contentsOf: [0xEF, 0xBF, 0xBD])
                idx += 1
            }
        }
        return String(bytes: cleaned, encoding: .utf8) ?? ""
    }
}

extension SQLiteDatabaseHelper {
    /// 会话已完成的上下文压缩次数与最近一次压缩耗时（秒）
    struct CompletedCompactStats: Sendable {
        let count: Int
        let lastDurationSec: Double?
    }

    /// 查询会话 steps 表中已完成上下文压缩步骤（step_type = 23 且 status = 3）总次数
    static func queryCompletedCompactCount(db: OpaquePointer) -> Int {
        queryCompletedCompactStats(db: db).count
    }

    /// 查询会话 steps 表中已完成上下文压缩步骤的次数及最近一次耗时（created -> finished/completed）
    static func queryCompletedCompactStats(db: OpaquePointer) -> CompletedCompactStats {
        let countSql = "SELECT COUNT(*) FROM steps WHERE step_type = 23 AND status = 3"
        var countStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, countSql, -1, &countStmt, nil) == SQLITE_OK,
              let validCountStmt = countStmt else {
            return CompletedCompactStats(count: 0, lastDurationSec: nil)
        }
        let count: Int
        if sqlite3_step(validCountStmt) == SQLITE_ROW {
            count = max(0, Int(sqlite3_column_int64(validCountStmt, 0)))
        } else {
            count = 0
        }
        sqlite3_finalize(validCountStmt)
        guard count > 0 else {
            return CompletedCompactStats(count: 0, lastDurationSec: nil)
        }

        let metaSql = "SELECT metadata FROM steps WHERE step_type = 23 AND status = 3 "
            + "AND metadata IS NOT NULL ORDER BY idx DESC LIMIT 1"
        var metaStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, metaSql, -1, &metaStmt, nil) == SQLITE_OK,
              let validMetaStmt = metaStmt else {
            return CompletedCompactStats(count: count, lastDurationSec: nil)
        }
        defer { sqlite3_finalize(validMetaStmt) }
        guard sqlite3_step(validMetaStmt) == SQLITE_ROW,
              let metadata = readBlobColumn(validMetaStmt, index: 0),
              !metadata.isEmpty else {
            return CompletedCompactStats(count: count, lastDurationSec: nil)
        }

        let meta = ProtobufWireDecoder.decode(metadata)
        let created = ProtobufWireDecoder.parseTimestamp(from: meta.getData(1))
        let completed = ProtobufWireDecoder.parseTimestamp(from: meta.getData(7))
        let finished = ProtobufWireDecoder.parseTimestamp(from: meta.getData(8))
        let endSec = finished > 0 ? finished : completed
        let duration: Double? = (created > 0 && endSec > created && (endSec - created) <= 600.0)
            ? ProtobufWireDecoder.roundTo1(endSec - created)
            : nil
        return CompletedCompactStats(count: count, lastDurationSec: duration)
    }
}
