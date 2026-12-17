import Foundation
import os

/// Codex rollout 解析输出的完整会话统计与账号级配额快照
public struct CodexRolloutSnapshot: Equatable, Sendable {
    public let stats: ConversationStatsSnapshot
    public let quotas: [QuotaBucket]
    public let latestQuotaTimestampSec: Double
    public let rawModelSlug: String?
    public let reasoningEffort: String?

    public init(
        stats: ConversationStatsSnapshot,
        quotas: [QuotaBucket],
        latestQuotaTimestampSec: Double,
        rawModelSlug: String?,
        reasoningEffort: String?
    ) {
        self.stats = stats
        self.quotas = quotas
        self.latestQuotaTimestampSec = latestQuotaTimestampSec
        self.rawModelSlug = rawModelSlug
        self.reasoningEffort = reasoningEffort
    }
}

/// Codex rollout JSONL 增量流式解析器（有界 5 会话 LRU 缓存 + 64KB 分块只读，严禁全量驻留大文件）
public final class CodexRolloutParser: @unchecked Sendable {
    static let maxCachedSessions = 5
    static let readChunkSize = 65_536
    static let maxRetainedSteps = 40
    static let maxTrendSteps = 24
    static let staleRunningTimeoutSec: Double = 180.0

    struct ParsedSessionAccumulator {
        let threadId: String
        let rolloutPath: String
        var inode: UInt64
        var nextByteOffset: UInt64
        var lastAccessSeq: UInt64

        var rawModelSlug: String?
        var activeModelSlugId: Int = 0
        var activeModelLabel: String
        var reasoningEffort: String?
        var modelsUsed: [String] = []
        var modelContextWindow: Int?

        var stepCount: Int = 0
        var hasSeenTokenUsageRecord: Bool = false
        var lastTokenCountCumulativeTotal: Int = 0
        var recentSteps: [StepMetrics] = []
        var sumInput: Int = 0
        var sumCached: Int = 0
        var sumOutput: Int = 0
        var sumThink: Int = 0
        var sumCandidate: Int = 0
        var latestContextTokens: Int = 0
        var latestOutputTokens: Int = 0
        var latestStreamTps: Double = 0
        var latestE2eTps: Double = 0
        var latestTtftSec: Double = 0
        var sumStreamTps: Double = 0
        var countStreamTps: Int = 0
        var sumE2eTps: Double = 0
        var countE2eTps: Int = 0
        var peakStreamTps: Double = 0
        var totalDurationSec: Double = 0
        var compactCount: Int = 0
        var lastCompactDurationSec: Double?
        var latestStepEndedAtSec: Double?

        // 实时运行态追踪
        var isTaskRunning: Bool = false
        var currentTurnStartSec: Double?
        var currentInferStartSec: Double?
        var currentFirstStreamSec: Double?
        var currentStepTtftSec: Double?
        var currentPhase: LiveActivityState = .idle
        var currentToolName: String?
        var currentToolTarget: String?
        var currentActionKind: ToolActionKind?
        var pendingActionsForNextStep: [ToolAction] = []
        var lastEventTimestampSec: Double = 0

        // 配额桶
        var latestQuotas: [QuotaBucket] = []
        var latestQuotaTimestampSec: Double = 0
    }

    private struct CacheBox {
        var sessionsByPath: [String: ParsedSessionAccumulator] = [:]
        var accessSeq: UInt64 = 0
    }

    private let modelCatalog: CodexModelsCatalogReader
    private let cacheLock = OSAllocatedUnfairLock(initialState: CacheBox())

    public init(modelCatalog: CodexModelsCatalogReader = CodexModelsCatalogReader()) {
        self.modelCatalog = modelCatalog
    }

    /// 增量解析指定线程的 rollout JSONL 文件并生成统一遥测统计快照
    public func parseRollout(
        threadId: String,
        rolloutPath: String,
        fallbackModelSlug: String? = nil,
        fallbackEffort: String? = nil,
        liveHints: CodexComposerLiveHints? = nil,
        nowSec: Double = Date().timeIntervalSince1970
    ) -> CodexRolloutSnapshot? {
        guard !rolloutPath.isEmpty,
              let stamp = SQLiteDatabaseHelper.fileStamp(atPath: rolloutPath),
              stamp.size >= 0 else {
            return nil
        }

        var acc = loadOrCreateAccumulator(
            threadId: threadId,
            rolloutPath: rolloutPath,
            stamp: stamp,
            fallbackModelSlug: fallbackModelSlug,
            fallbackEffort: fallbackEffort
        )

        let fileSize = UInt64(stamp.size)
        if fileSize > acc.nextByteOffset {
            consumeNewBytes(from: rolloutPath, fileSize: fileSize, into: &acc)
        }

        saveAccumulator(acc)
        return buildSnapshot(from: acc, liveHints: liveHints, nowSec: nowSec)
    }

    /// 快速从 rollout 文件尾部只读提取最新配额（用于全局最近更新线程同步账号级配额，最多读尾 128KB）
    public static func readLatestRateLimitsFromTail(
        rolloutPath: String,
        maxTailBytes: Int = 131_072
    ) -> (quotas: [QuotaBucket], timestampSec: Double)? {
        guard !rolloutPath.isEmpty,
              let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: rolloutPath)) else {
            return nil
        }
        defer { try? handle.close() }

        let endOffset: UInt64
        do {
            endOffset = try handle.seekToEnd()
        } catch {
            return nil
        }
        let startOffset = endOffset > UInt64(maxTailBytes) ? (endOffset - UInt64(maxTailBytes)) : 0
        do {
            try handle.seek(toOffset: startOffset)
        } catch {
            return nil
        }
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return nil }
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        if startOffset > 0 && !lines.isEmpty {
            lines.removeFirst()
        }
        for lineSlice in lines.reversed() {
            guard lineSlice.count >= 40 else { continue }
            guard let lineStr = String(bytes: lineSlice, encoding: .utf8),
                  lineStr.contains("\"rate_limits\""),
                  let obj = try? JSONSerialization.jsonObject(with: Data(lineSlice)) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any],
                  let rateLimits = payload["rate_limits"] as? [String: Any] else {
                continue
            }
            let buckets = parseRateLimitBuckets(from: rateLimits)
            if !buckets.isEmpty {
                let ts = parseTimestampSec(obj["timestamp"] as? String) ?? 0
                return (buckets, ts)
            }
        }
        return nil
    }
}

private extension CodexRolloutParser {
    func loadOrCreateAccumulator(
        threadId: String,
        rolloutPath: String,
        stamp: FileStamp,
        fallbackModelSlug: String?,
        fallbackEffort: String?
    ) -> ParsedSessionAccumulator {
        cacheLock.withLock { box in
            box.accessSeq &+= 1
            if var existing = box.sessionsByPath[rolloutPath],
               existing.inode == stamp.inode,
               UInt64(stamp.size) >= existing.nextByteOffset {
                existing.lastAccessSeq = box.accessSeq
                return existing
            }
            let initialLabel = fallbackModelSlug.map { modelCatalog.displayName(forSlug: $0) } ?? "-"
            let initialModelId = fallbackModelSlug.map { modelCatalog.stableModelId(forSlug: $0) } ?? 0
            let initialWindow = fallbackModelSlug.flatMap { modelCatalog.effectiveContextWindow(forSlugOrDisplayName: $0) }
            return ParsedSessionAccumulator(
                threadId: threadId,
                rolloutPath: rolloutPath,
                inode: stamp.inode,
                nextByteOffset: 0,
                lastAccessSeq: box.accessSeq,
                rawModelSlug: fallbackModelSlug,
                activeModelSlugId: initialModelId,
                activeModelLabel: initialLabel,
                reasoningEffort: fallbackEffort,
                modelContextWindow: initialWindow
            )
        }
    }

    func saveAccumulator(_ acc: ParsedSessionAccumulator) {
        cacheLock.withLock { box in
            box.sessionsByPath[acc.rolloutPath] = acc
            while box.sessionsByPath.count > Self.maxCachedSessions {
                if let oldestKey = box.sessionsByPath.min(by: { $0.value.lastAccessSeq < $1.value.lastAccessSeq })?.key {
                    box.sessionsByPath.removeValue(forKey: oldestKey)
                } else {
                    break
                }
            }
        }
    }

    /// 64KB 流式分块逐行扫描新增字节，严格只在完整换行符后推进 `nextByteOffset`（防半行写入截断）
    func consumeNewBytes(
        from rolloutPath: String,
        fileSize: UInt64,
        into acc: inout ParsedSessionAccumulator
    ) {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: rolloutPath)) else {
            return
        }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: acc.nextByteOffset)
        } catch {
            return
        }

        var carry = Data()
        var consumedOffset = acc.nextByteOffset
        while consumedOffset < fileSize {
            var reachedEOF = false
            autoreleasepool {
                guard let chunk = try? handle.read(upToCount: Self.readChunkSize), !chunk.isEmpty else {
                    reachedEOF = true
                    return
                }
                var buffer = carry.isEmpty ? chunk : (carry + chunk)
                carry.removeAll(keepingCapacity: true)

                var lineStart = buffer.startIndex
                while let nlIndex = buffer[lineStart...].firstIndex(of: 0x0A) {
                    let lineData = buffer[lineStart ..< nlIndex]
                    let byteLen = buffer.distance(from: lineStart, to: nlIndex) + 1
                    consumedOffset += UInt64(byteLen)
                    if !lineData.isEmpty {
                        processJSONLLine(Data(lineData), into: &acc)
                    }
                    lineStart = buffer.index(after: nlIndex)
                }
                if lineStart < buffer.endIndex {
                    carry = Data(buffer[lineStart...])
                }
                buffer.removeAll(keepingCapacity: false)
            }
            if reachedEOF { break }
        }
        acc.nextByteOffset = consumedOffset
    }
}

extension CodexRolloutParser {
    func resolveModelLabel(_ rawSlug: String) -> String {
        modelCatalog.displayName(forSlug: rawSlug)
    }

    func resolveModelWindow(_ rawSlug: String) -> Int? {
        modelCatalog.effectiveContextWindow(forSlugOrDisplayName: rawSlug)
    }

    func updateModelMetadata(slug: String, into acc: inout ParsedSessionAccumulator) {
        let trimmed = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        acc.rawModelSlug = trimmed
        acc.activeModelSlugId = modelCatalog.stableModelId(forSlug: trimmed)
        let label = resolveModelLabel(trimmed)
        acc.activeModelLabel = label
        if !acc.modelsUsed.contains(label) {
            acc.modelsUsed.append(label)
        }
        if acc.modelContextWindow == nil, let win = resolveModelWindow(trimmed) {
            acc.modelContextWindow = win
        }
    }
}
