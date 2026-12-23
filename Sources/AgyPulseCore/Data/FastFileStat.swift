import Darwin
import Foundation
import os

/// 轻量 POSIX `stat` 文件元数据快照（避免 Foundation `attributesOfItem` 触发 extra getattrlist / listxattr / 沙盒检查）
public struct FastFileMetadata: Equatable, Sendable {
    public let mtimeSec: Double
    public let fileSize: UInt64
    public let inode: UInt64

    public init(mtimeSec: Double, fileSize: UInt64, inode: UInt64) {
        self.mtimeSec = mtimeSec
        self.fileSize = fileSize
        self.inode = inode
    }
}

/// 零 Objective-C 桥接的文件元数据读取工具（仅走单次 `Darwin.stat` 系统调用）
public enum FastFileStat {
    public static func read(path: String) -> FastFileMetadata? {
        var st = Darwin.stat()
        guard Darwin.fstatat(AT_FDCWD, path, &st, 0) == 0 else {
            return nil
        }
        let mtime = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
        let size = st.st_size > 0 ? UInt64(st.st_size) : 0
        return FastFileMetadata(mtimeSec: mtime, fileSize: size, inode: UInt64(st.st_ino))
    }

    /// 扫描目录时仅对确实列出的 WAL 取时间戳。实际打开数据库仍独立复核 WAL 安全条件。
    static func latestDatabaseModification(path: String, fileName: String, walFiles: Set<String>) -> Double {
        let dbTime = modificationSec(path: path)
        guard walFiles.contains(fileName + "-wal") else { return dbTime }
        return max(dbTime, modificationSec(path: path + "-wal"))
    }

    public static func modificationSec(path: String) -> Double {
        read(path: path)?.mtimeSec ?? 0
    }
}

/// 会话标题索引库有界缓存（以 conversation_summaries.db 与 -wal 的 stat 指纹判定失效）
enum SummaryTitlesCache {
    private struct Entry {
        let dbMeta: FastFileMetadata
        let walMeta: FastFileMetadata?
        let titles: [String: String]
    }

    private struct State {
        var entries: [String: Entry] = [:]
        var lruKeys: [String] = []
    }

    private static let lock = OSAllocatedUnfairLock(initialState: State())
    private static let maxDirs = 8

    static func readOrLoad(
        in antigravityDir: URL,
        loader: (_ dbPath: String) -> [String: String]
    ) -> [String: String] {
        let dirPath = antigravityDir.path
        let dbPath = antigravityDir.appendingPathComponent("conversation_summaries.db", isDirectory: false).path
        guard let dbMeta = FastFileStat.read(path: dbPath) else {
            lock.withLock { state in
                state.entries.removeValue(forKey: dirPath)
                state.lruKeys.removeAll { $0 == dirPath }
            }
            return [:]
        }
        let walMeta = FastFileStat.read(path: "\(dbPath)-wal")
        if let hit = lock.withLock({ state -> [String: String]? in
            guard let entry = state.entries[dirPath],
                  entry.dbMeta == dbMeta,
                  entry.walMeta == walMeta else {
                return nil
            }
            return entry.titles
        }) {
            return hit
        }

        let loaded = loader(dbPath)
        lock.withLock { state in
            state.entries[dirPath] = Entry(dbMeta: dbMeta, walMeta: walMeta, titles: loaded)
            state.lruKeys.removeAll { $0 == dirPath }
            state.lruKeys.append(dirPath)
            while state.lruKeys.count > maxDirs {
                let evicted = state.lruKeys.removeFirst()
                state.entries.removeValue(forKey: evicted)
            }
        }
        return loaded
    }
}
