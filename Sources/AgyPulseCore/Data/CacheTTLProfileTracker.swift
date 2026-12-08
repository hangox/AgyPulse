import Foundation
import os

/// 单个会话数据库文件的增量扫描进度与尾部锚点
struct CacheTTLTrackedFileRecord: Codable, Equatable {
    var dbMtimeNs: Int64
    var dbSize: Int64
    var walMtimeNs: Int64
    var walSize: Int64
    var lastScannedIdx: Int
    var anchorModelId: Int?
    var anchorEndedAtSec: Double?
    var lastTouchedSec: Double
}

/// 磁盘持久化画像信封（仅保存紧凑的增量元数据与观测点，体积仅数 KB）
struct CacheTTLProfileDiskEnvelope: Codable {
    var version: Int = 1
    var lastFullScanAtSec: Double = 0
    var fileRecords: [String: CacheTTLTrackedFileRecord] = [:]
    var observationsByModel: [Int: [CacheTTLObservation]] = [:]
    var profile: CacheTTLProfileSnapshot = .empty
}

/// 内存状态容器
struct CacheTTLTrackerMemoryState {
    var lastFullScanAtSec: Double = 0
    var fileRecords: [String: CacheTTLTrackedFileRecord] = [:]
    var observationsByModel: [Int: [CacheTTLObservation]] = [:]
    var profile: CacheTTLProfileSnapshot = .empty
}

/// 本地对话库只读增量扫描与模型动态缓存 TTL 画像学习器
public final class CacheTTLProfileTracker: Sendable {
    public static let fullScanIntervalSec: TimeInterval = 1800.0
    public static let maxScannedFiles: Int = 80
    public static let maxFileAgeSec: TimeInterval = 45.0 * 86400.0
    public static let maxTrackedFiles: Int = 120
    public static let maxObservationsPerModel: Int = 240

    public let antigravityDir: URL
    public let cacheFileURL: URL
    let nowProvider: @Sendable () -> Date
    let stateLock: OSAllocatedUnfairLock<CacheTTLTrackerMemoryState>

    public init(
        antigravityDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity"),
        cacheFileURL: URL = CacheTTLProfileTracker.defaultCacheFileURL(),
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.antigravityDir = antigravityDir
        self.cacheFileURL = cacheFileURL
        self.nowProvider = nowProvider
        let loaded = Self.loadInitialState(from: cacheFileURL)
        self.stateLock = OSAllocatedUnfairLock(initialState: loaded)
    }

    /// 默认缓存文件路径：`~/Library/Application Support/AgyPulse/cache-ttl-profile.json`
    public static func defaultCacheFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AgyPulse/cache-ttl-profile.json")
    }

    /// 零 I/O 读取当前内存中的动态 TTL 画像快照
    public func currentProfile() -> CacheTTLProfileSnapshot {
        stateLock.withLock { $0.profile }
    }

    /// 判断全量增量扫描是否已到达刷新间隔（30 分钟）或尚未扫描过
    public func isFullScanStale() -> Bool {
        let nowSec = nowProvider().timeIntervalSince1970
        return stateLock.withLock { state in
            state.lastFullScanAtSec <= 0 || (nowSec - state.lastFullScanAtSec) >= Self.fullScanIntervalSec
        }
    }

    /// 增量扫描最近 80 个活跃对话库，提取长间隔缓存样本并更新各模型动态过期阈值
    @discardableResult
    public func refreshFullScan(force: Bool = false) -> CacheTTLProfileSnapshot {
        let nowSec = nowProvider().timeIntervalSince1970
        let shouldScan = stateLock.withLock { state in
            force || state.lastFullScanAtSec <= 0 || (nowSec - state.lastFullScanAtSec) >= Self.fullScanIntervalSec
        }
        guard shouldScan else {
            return currentProfile()
        }

        let candidates = listCandidateDatabases(nowSec: nowSec)
        var working = stateLock.withLock { $0 }
        var hasNewObservation = false

        for item in candidates {
            let result = scanSingleDatabaseIfChanged(
                conversationId: item.conversationId,
                dbPath: item.dbPath,
                existingRecord: working.fileRecords[item.conversationId],
                nowSec: nowSec
            )
            if let updatedRecord = result.updatedRecord {
                working.fileRecords[item.conversationId] = updatedRecord
            }
            if !result.newObservations.isEmpty {
                hasNewObservation = true
                appendObservations(result.newObservations, into: &working.observationsByModel)
            }
        }

        pruneTrackedFiles(in: &working)
        working.lastFullScanAtSec = nowSec
        if hasNewObservation || working.profile.updatedAtSec <= 0 {
            working.profile = CacheTTLEstimator.buildProfile(
                observationsByModel: working.observationsByModel,
                nowSec: nowSec
            )
        }

        let finalState = working
        stateLock.withLock { $0 = finalState }
        Self.writeEnvelope(from: finalState, to: cacheFileURL)
        return finalState.profile
    }

    /// 针对单个活跃会话增量追加新完成步骤的观测点；无变化或无新样本时返回 nil
    @discardableResult
    public func refreshSingleConversation(conversationId: String) -> CacheTTLProfileSnapshot? {
        guard ConversationSQLiteReader.isValidConversationId(conversationId) else {
            return nil
        }
        let dbPath = antigravityDir
            .appendingPathComponent("conversations/\(conversationId).db", isDirectory: false)
            .path
        guard FileManager.default.fileExists(atPath: dbPath) else {
            return nil
        }

        let nowSec = nowProvider().timeIntervalSince1970
        let existing = stateLock.withLock { $0.fileRecords[conversationId] }
        let result = scanSingleDatabaseIfChanged(
            conversationId: conversationId,
            dbPath: dbPath,
            existingRecord: existing,
            nowSec: nowSec
        )
        guard result.updatedRecord != nil || !result.newObservations.isEmpty else {
            return nil
        }

        typealias UpdateResult = (envelopeState: CacheTTLTrackerMemoryState, nextProfile: CacheTTLProfileSnapshot?)
        let updatedSnapshot: UpdateResult = stateLock.withLock { state in
            if let updatedRecord = result.updatedRecord {
                state.fileRecords[conversationId] = updatedRecord
            }
            pruneTrackedFiles(in: &state)
            guard !result.newObservations.isEmpty else {
                return (state, nil)
            }
            appendObservations(result.newObservations, into: &state.observationsByModel)
            let nextProfile = CacheTTLEstimator.buildProfile(
                observationsByModel: state.observationsByModel,
                nowSec: nowSec
            )
            state.profile = nextProfile
            return (state, nextProfile)
        }
        Self.writeEnvelope(from: updatedSnapshot.envelopeState, to: cacheFileURL)
        return updatedSnapshot.nextProfile
    }
}

private extension CacheTTLProfileTracker {
    static func loadInitialState(from url: URL) -> CacheTTLTrackerMemoryState {
        guard let data = try? Data(contentsOf: url),
              let envelope = try? JSONDecoder().decode(CacheTTLProfileDiskEnvelope.self, from: data) else {
            return CacheTTLTrackerMemoryState()
        }
        return CacheTTLTrackerMemoryState(
            lastFullScanAtSec: envelope.lastFullScanAtSec,
            fileRecords: envelope.fileRecords,
            observationsByModel: envelope.observationsByModel,
            profile: envelope.profile
        )
    }

    static func writeEnvelope(from state: CacheTTLTrackerMemoryState, to url: URL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let envelope = CacheTTLProfileDiskEnvelope(
            version: 1,
            lastFullScanAtSec: state.lastFullScanAtSec,
            fileRecords: state.fileRecords,
            observationsByModel: state.observationsByModel,
            profile: state.profile
        )
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
