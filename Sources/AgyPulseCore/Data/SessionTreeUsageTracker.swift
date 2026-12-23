import Foundation
import os
import SQLite3

/// 当前会话衍生子树（Swarm 队友与嵌套 Subagent）Token 消耗的只读增量汇总引擎
public final class SessionTreeUsageTracker: Sendable {
    static let maxCachedChildren = 64
    static let maxTraversalDepth = 6
    static let maxDescendants = 64

    struct UsageAccumulator: Equatable {
        var stepCount: Int = 0
        var inputTokens: Int = 0
        var cachedTokens: Int = 0
        var outputTokens: Int = 0
        var thinkingTokens: Int = 0
        var candidateTokens: Int = 0
        var totalDurationSec: Double = 0

        mutating func append(usage: StepUsageFields) {
            stepCount += 1
            inputTokens += usage.inputTokens
            cachedTokens += usage.cachedTokens
            outputTokens += usage.outputTokens
            thinkingTokens += usage.thinkingTokens
            candidateTokens += usage.candidateTokens
            totalDurationSec += usage.durationSec
        }

        func combined(with other: UsageAccumulator) -> UsageAccumulator {
            UsageAccumulator(
                stepCount: stepCount + other.stepCount,
                inputTokens: inputTokens + other.inputTokens,
                cachedTokens: cachedTokens + other.cachedTokens,
                outputTokens: outputTokens + other.outputTokens,
                thinkingTokens: thinkingTokens + other.thinkingTokens,
                candidateTokens: candidateTokens + other.candidateTokens,
                totalDurationSec: totalDurationSec + other.totalDurationSec
            )
        }
    }

    struct StepUsageFields {
        let idx: Int
        let isTerminal: Bool
        let inputTokens: Int
        let cachedTokens: Int
        let outputTokens: Int
        let thinkingTokens: Int
        let candidateTokens: Int
        let durationSec: Double
    }

    struct CachedChildEntry {
        var dbStamp: FileStamp
        var walStamp: FileStamp?
        var committed: UsageAccumulator = UsageAccumulator()
        var transient: UsageAccumulator = UsageAccumulator()
        var lastCommittedIdx: Int = -1
    }

    struct TrackerCacheState {
        var entries: [String: CachedChildEntry] = [:]
        var lruOrder: [String] = []
        var rootSnapshots: [String: SessionTreeUsageSnapshot] = [:]
        var rootLruOrder: [String] = []
    }

    static let maxCachedRootSnapshots = 16

    struct CandidateChildNode {
        let conversationId: String
        var displayName: String
        var isSwarmMember: Bool
        var depth: Int
        var isRunning: Bool
    }

    private let antigravityDir: URL
    let cacheLock = OSAllocatedUnfairLock(initialState: TrackerCacheState())

    public init(
        antigravityDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity")
    ) {
        self.antigravityDir = antigravityDir
    }

    /// 零 I/O 读取内存中已缓存的根会话衍生树汇总
    public func cachedTreeUsage(rootConversationId: String) -> SessionTreeUsageSnapshot? {
        let trimmedRoot = rootConversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRoot.isEmpty else { return nil }
        return cacheLock.withLock { $0.rootSnapshots[trimmedRoot] }
    }

    /// 零磁盘 I/O 快速判断指定根会话在内存中是否存在潜在衍生子会话（parent 或 Swarm）
    public func hasPotentialDescendants(
        rootConversationId: String,
        summaryStatuses: [String: ConversationSummaryRunStatus],
        swarmSession: SwarmSessionSnapshot?
    ) -> Bool {
        let trimmedRoot = rootConversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ConversationSQLiteReader.isValidConversationId(trimmedRoot) else { return false }
        if let swarmSession,
           swarmSession.coordinatorConversationId == trimmedRoot,
           swarmSession.members.contains(where: {
               let memberId = $0.conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
               return memberId != trimmedRoot && ConversationSQLiteReader.isValidConversationId(memberId)
           }) {
            return true
        }
        return summaryStatuses.contains { convId, status in
            !status.parentConversationId.isEmpty
                && status.parentConversationId.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedRoot
                && ConversationSQLiteReader.isValidConversationId(convId)
        }
    }

    /// 汇总指定根会话名下全部衍生子会话的消耗明细（零 step_payload 解包，命中 LRU 指纹直接 O(1) 返回）
    public func resolveTreeUsage(
        rootConversationId: String,
        summaryStatuses: [String: ConversationSummaryRunStatus],
        swarmSession: SwarmSessionSnapshot?
    ) -> SessionTreeUsageSnapshot {
        let trimmedRoot = rootConversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ConversationSQLiteReader.isValidConversationId(trimmedRoot) else {
            return .empty
        }

        let candidates = collectDescendantCandidates(
            rootId: trimmedRoot,
            summaryStatuses: summaryStatuses,
            swarmSession: swarmSession
        )
        guard !candidates.isEmpty else {
            storeRootSnapshot(.empty, for: trimmedRoot)
            return .empty
        }

        var children: [DerivedChildSessionUsage] = []
        children.reserveCapacity(candidates.count)
        for node in candidates {
            guard let totals = readChildUsageTotals(conversationId: node.conversationId) else {
                continue
            }
            let totalTok = totals.inputTokens + totals.cachedTokens + totals.outputTokens
            guard totals.stepCount > 0 || totalTok > 0 else {
                continue
            }
            children.append(
                DerivedChildSessionUsage(
                    conversationId: node.conversationId, displayName: node.displayName,
                    isSwarmMember: node.isSwarmMember, depth: node.depth, isRunning: node.isRunning,
                    stepCount: totals.stepCount, inputTokens: totals.inputTokens,
                    cachedTokens: totals.cachedTokens, outputTokens: totals.outputTokens,
                    thinkingTokens: totals.thinkingTokens, candidateTokens: totals.candidateTokens,
                    totalDurationSec: ProtobufWireDecoder.roundTo1(totals.totalDurationSec)
                )
            )
        }

        children.sort { lhs, rhs in
            if lhs.totalTokens != rhs.totalTokens {
                return lhs.totalTokens > rhs.totalTokens
            }
            return lhs.displayName < rhs.displayName
        }
        let resolved = SessionTreeUsageSnapshot(children: children)
        storeRootSnapshot(resolved, for: trimmedRoot)
        return resolved
    }

    /// 仅供测试观测的当前 LRU 缓存条目数
    func cachedEntryCount() -> Int {
        cacheLock.withLock { $0.entries.count }
    }

    func storeRootSnapshot(_ snapshot: SessionTreeUsageSnapshot, for rootId: String) {
        cacheLock.withLock { state in
            state.rootSnapshots[rootId] = snapshot
            state.rootLruOrder.removeAll { $0 == rootId }
            state.rootLruOrder.append(rootId)
            while state.rootLruOrder.count > Self.maxCachedRootSnapshots {
                let evicted = state.rootLruOrder.removeFirst()
                state.rootSnapshots.removeValue(forKey: evicted)
            }
        }
    }
}

private extension SessionTreeUsageTracker {
    func collectDescendantCandidates(
        rootId: String,
        summaryStatuses: [String: ConversationSummaryRunStatus],
        swarmSession: SwarmSessionSnapshot?
    ) -> [CandidateChildNode] {
        var childrenByParent: [String: [(id: String, status: ConversationSummaryRunStatus)]] = [:]
        for (convId, status) in summaryStatuses {
            let parentId = status.parentConversationId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !parentId.isEmpty, ConversationSQLiteReader.isValidConversationId(convId) else { continue }
            childrenByParent[parentId, default: []].append((convId, status))
        }

        var nodesById: [String: CandidateChildNode] = [:]
        var queue: [(id: String, depth: Int)] = [(rootId, 0)]
        var visited: Set<String> = [rootId]
        var cursor = 0

        while cursor < queue.count, nodesById.count < Self.maxDescendants {
            let (currentId, depth) = queue[cursor]
            cursor += 1
            guard depth < Self.maxTraversalDepth else { continue }
            for (childId, status) in Self.orderedChildren(childrenByParent[currentId] ?? []) {
                guard visited.insert(childId).inserted else { continue }
                let nextDepth = depth + 1
                let running = !status.killed && status.status == "CASCADE_RUN_STATUS_RUNNING"
                nodesById[childId] = CandidateChildNode(
                    conversationId: childId,
                    displayName: resolvedDisplayName(agentName: status.agentName, conversationId: childId),
                    isSwarmMember: false, depth: nextDepth, isRunning: running
                )
                queue.append((childId, nextDepth))
                if nodesById.count >= Self.maxDescendants { break }
            }
        }
        mergeSwarmMembers(rootId: rootId, swarmSession: swarmSession, into: &nodesById)
        return Array(nodesById.values)
    }

    func mergeSwarmMembers(
        rootId: String,
        swarmSession: SwarmSessionSnapshot?,
        into nodesById: inout [String: CandidateChildNode]
    ) {
        guard let swarmSession, swarmSession.coordinatorConversationId == rootId else { return }
        for member in swarmSession.members {
            let memberId = member.conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard memberId != rootId, ConversationSQLiteReader.isValidConversationId(memberId) else {
                continue
            }
            let memberName = member.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let isWorking = member.activity == .working
            if var existing = nodesById[memberId] {
                existing.isSwarmMember = true
                if !memberName.isEmpty {
                    existing.displayName = memberName
                }
                existing.isRunning = existing.isRunning || isWorking
                nodesById[memberId] = existing
            } else if nodesById.count < Self.maxDescendants {
                nodesById[memberId] = CandidateChildNode(
                    conversationId: memberId,
                    displayName: resolvedDisplayName(agentName: memberName, conversationId: memberId),
                    isSwarmMember: true,
                    depth: 1,
                    isRunning: isWorking
                )
            }
        }
    }

    func resolvedDisplayName(agentName: String, conversationId: String) -> String {
        let trimmed = agentName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        let prefix = String(conversationId.prefix(6))
        return L10n.tr("子代理 · \(prefix)", en: "subagent-\(prefix)")
    }

    func readChildUsageTotals(conversationId: String) -> UsageAccumulator? {
        let dbPath = antigravityDir
            .appendingPathComponent("conversations", isDirectory: true)
            .appendingPathComponent("\(conversationId).db", isDirectory: false)
            .path

        guard let dbStamp = SQLiteDatabaseHelper.fileStamp(atPath: dbPath) else {
            cacheLock.withLock { state in
                state.entries.removeValue(forKey: conversationId)
                state.lruOrder.removeAll { $0 == conversationId }
            }
            return nil
        }
        let walStamp = SQLiteDatabaseHelper.fileStamp(atPath: "\(dbPath)-wal")

        let cachedHit = cacheLock.withLock { state -> CachedChildEntry? in
            guard let entry = state.entries[conversationId],
                  entry.dbStamp == dbStamp,
                  entry.walStamp == walStamp else {
                return state.entries[conversationId]
            }
            touchLRU(conversationId, in: &state)
            return entry
        }

        if let hit = cachedHit, hit.dbStamp == dbStamp, hit.walStamp == walStamp {
            return hit.committed.combined(with: hit.transient)
        }

        let updatedEntry = scanChildDatabaseIncremental(
            dbPath: dbPath,
            dbStamp: dbStamp,
            walStamp: walStamp,
            previous: cachedHit.flatMap { $0.dbStamp.inode == dbStamp.inode && $0.dbStamp.size <= dbStamp.size ? $0 : nil }
        )
        guard let updatedEntry else {
            return cachedHit.map { $0.committed.combined(with: $0.transient) }
        }

        cacheLock.withLock { state in
            state.entries[conversationId] = updatedEntry
            touchLRU(conversationId, in: &state)
            while state.lruOrder.count > Self.maxCachedChildren {
                let evicted = state.lruOrder.removeFirst()
                state.entries.removeValue(forKey: evicted)
            }
        }
        return updatedEntry.committed.combined(with: updatedEntry.transient)
    }

    func touchLRU(_ conversationId: String, in state: inout TrackerCacheState) {
        state.lruOrder.removeAll { $0 == conversationId }
        state.lruOrder.append(conversationId)
    }

    func scanChildDatabaseIncremental(
        dbPath: String,
        dbStamp: FileStamp,
        walStamp: FileStamp?,
        previous: CachedChildEntry?
    ) -> CachedChildEntry? {
        guard let db = try? SQLiteDatabaseHelper.openReadOnly(at: dbPath) else {
            return nil
        }
        defer { sqlite3_close(db) }

        var committed = previous?.committed ?? UsageAccumulator()
        var transient = UsageAccumulator()
        var lastCommittedIdx = previous?.lastCommittedIdx ?? -1
        var encounteredNonTerminal = false

        let sql = """
            SELECT idx, status, metadata FROM steps
            WHERE step_type = 15 AND idx > ? AND metadata IS NOT NULL
            ORDER BY idx ASC
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return nil
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(lastCommittedIdx))

        while sqlite3_step(validStmt) == SQLITE_ROW {
            let idx = Int(sqlite3_column_int64(validStmt, 0))
            let status = Int(sqlite3_column_int64(validStmt, 1))
            let metadata = SQLiteDatabaseHelper.readBlobColumn(validStmt, index: 2)
            guard let parsed = parseStepUsage(idx: idx, status: status, metadata: metadata) else {
                continue
            }
            if !encounteredNonTerminal && parsed.isTerminal {
                committed.append(usage: parsed)
                lastCommittedIdx = parsed.idx
            } else {
                encounteredNonTerminal = true
                transient.append(usage: parsed)
            }
        }

        return CachedChildEntry(
            dbStamp: dbStamp,
            walStamp: walStamp,
            committed: committed,
            transient: transient,
            lastCommittedIdx: lastCommittedIdx
        )
    }

    func parseStepUsage(idx: Int, status: Int, metadata: Data?) -> StepUsageFields? {
        guard let metadata, !metadata.isEmpty else { return nil }
        let meta = ProtobufWireDecoder.decode(metadata)
        guard let usage = meta.getSubmessage(9) else { return nil }

        let startTime = ProtobufWireDecoder.parseTimestamp(from: meta.getData(1))
        let endTime = ProtobufWireDecoder.parseTimestamp(from: meta.getData(7))
        let durationSec = endTime > startTime ? (endTime - startTime) : 0

        return StepUsageFields(
            idx: idx,
            isTerminal: StepRowParser.isTerminalStatus(status),
            inputTokens: max(0, usage.getVarint(2)),
            cachedTokens: max(0, usage.getVarint(5)),
            outputTokens: max(0, usage.getVarint(3)),
            thinkingTokens: max(0, usage.getVarint(9)),
            candidateTokens: max(0, usage.getVarint(10)),
            durationSec: durationSec
        )
    }
}
