import Foundation

/// 线程安全的全量历史+增量日志尾随读取器（默认监听桌面端 `language_server.log`）
public final class BackgroundAuditLogMonitor: @unchecked Sendable {
    private static let maxInitialReadBytes: UInt64 = 32 * 1024 * 1024
    private static let maxCachedEvents = 1000
    public static let maxLookbackSec: TimeInterval = 300

    public let logFileURL: URL

    private let lock = NSLock()
    private let startupCutoffDate: Date?
    private var hasInitializedOffset = false
    private var lastInode: UInt64?
    private var readOffset: UInt64 = 0
    private var pendingRemainder = ""
    private var parser = BackgroundAuditLogParser()
    private var cachedEvents: [BackgroundAuditEvent] = []
    private var revision: UInt64 = 0

    public init(
        logFileURL: URL = BackgroundAuditLogMonitor.defaultDesktopLogURL(),
        startupCutoffDate: Date? = nil
    ) {
        self.logFileURL = logFileURL
        self.startupCutoffDate = startupCutoffDate
    }

    public static func defaultDesktopLogURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Antigravity/language_server.log", isDirectory: false)
    }

    /// 增量读取新增日志并返回当前保留的完整事件快照与版本号（支持历史回溯与无变化快速跳过）
    public func pollAndSnapshot(referenceDate: Date = Date()) -> (events: [BackgroundAuditEvent], revision: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        _ = consumeUpdatesLocked(referenceDate: referenceDate, externalBackfill: nil)
        return (cachedEvents, revision)
    }

    /// 增量读取新增日志并返回本轮新产生的重型安全复审事件
    public func pollNewEvents(
        referenceDate: Date = Date(),
        updateModelHandler: ((String, String) -> Void)? = nil
    ) -> [BackgroundAuditEvent] {
        lock.lock()
        defer { lock.unlock() }
        return consumeUpdatesLocked(referenceDate: referenceDate, externalBackfill: updateModelHandler)
    }

    private func consumeUpdatesLocked(
        referenceDate: Date,
        externalBackfill: ((String, String) -> Void)?
    ) -> [BackgroundAuditEvent] {
        guard let (fileSize, inode) = currentFileAttributes() else { return [] }
        let isInitialRead = syncReadOffset(fileSize: fileSize, inode: inode)
        guard fileSize > readOffset,
              let lines = readAppendedLines(isInitialRead: isInitialRead) else {
            return []
        }

        var didMutateExisting = false
        let parsed = parser.ingestLines(lines, referenceDate: referenceDate) { update in
            if self.applyBackfillLocked(update) {
                didMutateExisting = true
            }
            if let modelName = update.modelName {
                externalBackfill?(update.monitorName, modelName)
            }
        }
        let filtered: [BackgroundAuditEvent]
        if isInitialRead, let cutoff = startupCutoffDate {
            filtered = parsed.filter { $0.timestamp >= cutoff }
        } else {
            filtered = parsed
        }
        if !filtered.isEmpty {
            cachedEvents.append(contentsOf: filtered)
            if cachedEvents.count > Self.maxCachedEvents {
                cachedEvents = Array(cachedEvents.suffix(Self.maxCachedEvents))
            }
            revision &+= 1
        } else if didMutateExisting {
            revision &+= 1
        }
        return filtered
    }

    private func applyBackfillLocked(_ update: BackgroundAuditLogParser.EventBackfillUpdate) -> Bool {
        var mutated = false
        if let modelName = update.modelName,
           let idx = cachedEvents.lastIndex(where: { $0.monitorName == update.monitorName && $0.modelName == nil }) {
            cachedEvents[idx].modelName = modelName
            mutated = true
        }
        if let completedAt = update.completedAt,
           let idx = cachedEvents.lastIndex(where: { $0.monitorName == update.monitorName && $0.completedAt == nil }) {
            cachedEvents[idx].completedAt = completedAt
            if let duration = update.durationSec {
                cachedEvents[idx].durationSec = duration
            }
            mutated = true
        }
        return mutated
    }

    private func currentFileAttributes() -> (fileSize: UInt64, inode: UInt64?)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logFileURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.uint64Value else {
            return nil
        }
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
        return (fileSize, inode)
    }

    private func syncReadOffset(fileSize: UInt64, inode: UInt64?) -> Bool {
        if !hasInitializedOffset {
            hasInitializedOffset = true
            lastInode = inode
            readOffset = fileSize > Self.maxInitialReadBytes ? (fileSize - Self.maxInitialReadBytes) : 0
            return true
        }
        if lastInode != inode || fileSize < readOffset {
            // 文件发生轮转或截断，安全重置偏移量与历史缓存
            lastInode = inode
            readOffset = 0
            pendingRemainder = ""
            parser = BackgroundAuditLogParser()
            cachedEvents.removeAll()
            revision &+= 1
        }
        return false
    }

    private func readAppendedLines(isInitialRead: Bool) -> [String]? {
        guard let handle = try? FileHandle(forReadingFrom: logFileURL) else { return nil }
        defer { try? handle.close() }

        do {
            try handle.seek(toOffset: readOffset)
            let data = handle.readDataToEndOfFile()
            readOffset += UInt64(data.count)
            guard !data.isEmpty else { return nil }

            let chunk = String(bytes: data, encoding: .utf8) ?? ""
            let combined = pendingRemainder + chunk
            var lines = combined.components(separatedBy: "\n")
            if !chunk.hasSuffix("\n") {
                pendingRemainder = lines.removeLast()
            } else {
                pendingRemainder = ""
                if lines.last == "" {
                    lines.removeLast()
                }
            }
            if isInitialRead, readOffset > UInt64(data.count), !lines.isEmpty {
                lines.removeFirst()
            }
            return lines
        } catch {
            return nil
        }
    }
}
