import Foundation
import os

private struct RecapCacheDiskEnvelope: Codable {
    var entries: [SessionRecapCacheEntry]
}

private struct RecapCacheMemoryState {
    var order: [String] = []
    var entries: [String: SessionRecapCacheEntry] = [:]
}

/// 静态会话 Recap 磁盘缓存仓（按 conversationId 建索引，按 lastStepIdx 精准失效，最多保留 100 条 LRU）
public final class SessionRecapCacheStore: Sendable {
    public static let defaultMaxEntries = 100

    public let fileURL: URL
    public let maxEntries: Int
    private let stateLock: OSAllocatedUnfairLock<RecapCacheMemoryState>

    public init(
        fileURL: URL = SessionRecapCacheStore.defaultCacheFileURL(),
        maxEntries: Int = SessionRecapCacheStore.defaultMaxEntries
    ) {
        self.fileURL = fileURL
        self.maxEntries = max(1, maxEntries)
        let loaded = Self.loadInitialState(from: fileURL, limit: max(1, maxEntries))
        self.stateLock = OSAllocatedUnfairLock(initialState: loaded)
    }

    /// 默认缓存文件路径：`~/Library/Application Support/AgyPulse/recap-cache.json`
    public static func defaultCacheFileURL() -> URL {
        applicationSupportDirectory().appendingPathComponent("recap-cache.json")
    }

    /// 按会话 ID 与最新步骤号查询缓存；仅当步骤号完全一致时命中
    public func lookup(conversationId: String, lastStepIdx: Int) -> SessionRecapCacheEntry? {
        guard !conversationId.isEmpty else { return nil }
        return stateLock.withLock { state in
            guard let entry = state.entries[conversationId],
                  entry.lastStepIdx == lastStepIdx else {
                return nil
            }
            touchOrder(conversationId, in: &state)
            return entry
        }
    }

    /// 写入或刷新会话缓存并原子持久化到磁盘
    public func save(_ entry: SessionRecapCacheEntry) {
        guard !entry.conversationId.isEmpty else { return }
        let snapshotToWrite: [SessionRecapCacheEntry] = stateLock.withLock { state in
            state.entries[entry.conversationId] = entry
            touchOrder(entry.conversationId, in: &state)
            while state.order.count > maxEntries {
                let evicted = state.order.removeFirst()
                state.entries.removeValue(forKey: evicted)
            }
            return state.order.compactMap { state.entries[$0] }
        }
        Self.writeEntries(snapshotToWrite, to: fileURL)
    }

    /// 清空全部 Recap 缓存并落盘
    public func clearAll() {
        stateLock.withLock { state in
            state.order.removeAll()
            state.entries.removeAll()
        }
        Self.writeEntries([], to: fileURL)
    }

    /// 返回当前已缓存的会话条数
    public func entryCount() -> Int {
        stateLock.withLock { $0.entries.count }
    }
}

private extension SessionRecapCacheStore {
    static func applicationSupportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AgyPulse", isDirectory: true)
    }

    static func loadInitialState(from url: URL, limit: Int) -> RecapCacheMemoryState {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(RecapCacheDiskEnvelope.self, from: data) else {
            return RecapCacheMemoryState()
        }
        var state = RecapCacheMemoryState()
        for entry in decoded.entries.suffix(limit) where !entry.conversationId.isEmpty {
            state.entries[entry.conversationId] = entry
            state.order.removeAll { $0 == entry.conversationId }
            state.order.append(entry.conversationId)
        }
        return state
    }

    static func writeEntries(_ entries: [SessionRecapCacheEntry], to url: URL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(RecapCacheDiskEnvelope(entries: entries)) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func touchOrder(_ id: String, in state: inout RecapCacheMemoryState) {
        state.order.removeAll { $0 == id }
        state.order.append(id)
    }
}

private struct RecapSecretDiskPayload: Codable {
    var openAIAPIKey: String
}

/// 独立密钥存储（默认写盘至 `0600` 权限 JSON，不随 UserDefaults 明文同步导出）
public final class SessionRecapSecretStore: Sendable {
    public let fileURL: URL
    private let lock = OSAllocatedUnfairLock(initialState: ())

    public init(fileURL: URL = SessionRecapSecretStore.defaultSecretFileURL()) {
        self.fileURL = fileURL
    }

    public static func defaultSecretFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AgyPulse/recap-secrets.json")
    }

    public func loadOpenAIAPIKey() -> String {
        lock.withLock { _ in
            guard let data = try? Data(contentsOf: fileURL),
                  let payload = try? JSONDecoder().decode(RecapSecretDiskPayload.self, from: data) else {
                return ""
            }
            return payload.openAIAPIKey
        }
    }

    public func saveOpenAIAPIKey(_ apiKey: String) {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.withLock { _ in
            let dir = fileURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let payload = RecapSecretDiskPayload(openAIAPIKey: trimmed)
            guard let data = try? JSONEncoder().encode(payload) else { return }
            try? data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: fileURL.path
            )
        }
    }
}
