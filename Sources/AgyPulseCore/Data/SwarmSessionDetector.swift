import Foundation
import os

/// Swarm / 子代理协同实时只读探测引擎（OSAllocatedUnfairLock 缓存 members.json 指纹与 board.jsonl 增量偏移）
public final class SwarmSessionDetector: Sendable {
    public static let idleSwarmGracePeriodSec: TimeInterval = 900.0
    static let maxCachedSwarms = 8
    static let maxRecentInteractions = 24

    struct RawMemberSpec {
        let name: String
        let conversationId: String
        let role: String
        let phase: String
        let wakeMode: String
        let lastReadSeq: Int
        let killed: Bool
    }

    struct CachedMembersEntry {
        let stamp: FileStamp
        let title: String
        let rawMembers: [RawMemberSpec]
    }

    struct CachedBoardEntry {
        var inode: UInt64
        var byteOffset: UInt64
        var events: [SwarmInteractionEvent]
        var latestSeq: Int
    }

    struct DetectorCache {
        var membersByPath: [String: CachedMembersEntry] = [:]
        var membersLRU: [String] = []
        var boardsByPath: [String: CachedBoardEntry] = [:]
        var boardsLRU: [String] = []
    }

    let cacheLock = OSAllocatedUnfairLock(initialState: DetectorCache())
    let nowProvider: @Sendable () -> Date

    public init(nowProvider: @escaping @Sendable () -> Date = Date.init) {
        self.nowProvider = nowProvider
    }

    /// 探测当前会话所属的 Swarm 团队或普通子代理协同快照；无协同或已全部终止时返回 nil
    public func detect(
        antigravityDir: URL,
        conversationId: String,
        summaryStatuses: [String: ConversationSummaryRunStatus]
    ) -> SwarmSessionSnapshot? {
        let trimmedId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ConversationSQLiteReader.isValidConversationId(trimmedId) else {
            return nil
        }

        if let coordinatorId = resolveSwarmCoordinatorId(
            antigravityDir: antigravityDir,
            conversationId: trimmedId,
            summaryStatuses: summaryStatuses
        ) {
            return detectNativeSwarm(
                antigravityDir: antigravityDir,
                coordinatorId: coordinatorId,
                summaryStatuses: summaryStatuses
            )
        }

        return detectSubagents(
            conversationId: trimmedId,
            summaryStatuses: summaryStatuses
        )
    }
}

private extension SwarmSessionDetector {
    func swarmDirectoryURL(antigravityDir: URL, coordinatorId: String) -> URL {
        antigravityDir.appendingPathComponent("brain", isDirectory: true)
            .appendingPathComponent(coordinatorId, isDirectory: true)
            .appendingPathComponent(".system_generated", isDirectory: true)
            .appendingPathComponent("swarm", isDirectory: true)
    }

    func resolveSwarmCoordinatorId(
        antigravityDir: URL, conversationId: String, summaryStatuses: [String: ConversationSummaryRunStatus]
    ) -> String? {
        let ownURL = swarmDirectoryURL(antigravityDir: antigravityDir, coordinatorId: conversationId)
            .appendingPathComponent("members.json", isDirectory: false)
        if FileManager.default.fileExists(atPath: ownURL.path) { return conversationId }
        guard let parentId = summaryStatuses[conversationId]?.parentConversationId,
              !parentId.isEmpty, ConversationSQLiteReader.isValidConversationId(parentId) else { return nil }
        let parentURL = swarmDirectoryURL(antigravityDir: antigravityDir, coordinatorId: parentId)
            .appendingPathComponent("members.json", isDirectory: false)
        return FileManager.default.fileExists(atPath: parentURL.path) ? parentId : nil
    }

    func detectNativeSwarm(
        antigravityDir: URL, coordinatorId: String, summaryStatuses: [String: ConversationSummaryRunStatus]
    ) -> SwarmSessionSnapshot? {
        let swarmDir = swarmDirectoryURL(antigravityDir: antigravityDir, coordinatorId: coordinatorId)
        let membersURL = swarmDir.appendingPathComponent("members.json", isDirectory: false)
        guard let parsed = loadMembersCached(at: membersURL, coordinatorId: coordinatorId) else { return nil }

        let members = resolveMemberSnapshots(rawMembers: parsed.rawMembers, summaryStatuses: summaryStatuses)
        guard members.contains(where: { !$0.isKilled && $0.role != "coordinator" }) else { return nil }

        let memberNames = Set(members.map(\.name))
        let boardURL = swarmDir.appendingPathComponent("board.jsonl", isDirectory: false)
        let boardResult = tailBoardEvents(at: boardURL, memberNames: memberNames)
        if isStaleIdleNativeSwarm(
            members: members, boardEvents: boardResult.events, swarmDir: swarmDir, summaryStatuses: summaryStatuses
        ) {
            return nil
        }
        let maxReadSeq = members.map(\.lastReadSeq).max() ?? 0
        let latestSeq = max(boardResult.latestSeq, maxReadSeq)

        return SwarmSessionSnapshot(
            mode: .swarm, coordinatorConversationId: coordinatorId, title: parsed.title,
            members: members, recentInteractions: boardResult.events, latestSeq: latestSeq
        )
    }

    func loadMembersCached(
        at membersURL: URL,
        coordinatorId: String
    ) -> (title: String, rawMembers: [RawMemberSpec])? {
        let path = membersURL.path
        guard let stamp = SQLiteDatabaseHelper.fileStamp(atPath: path) else {
            cacheLock.withLock { state in
                state.membersByPath.removeValue(forKey: path)
                state.membersLRU.removeAll { $0 == path }
            }
            return nil
        }

        if let hit = cacheLock.withLock({ state -> CachedMembersEntry? in
            guard let entry = state.membersByPath[path], entry.stamp == stamp else {
                return nil
            }
            return entry
        }) {
            return (hit.title, hit.rawMembers)
        }

        guard let data = try? Data(contentsOf: membersURL),
              let parsed = parseMembersJSON(data, coordinatorId: coordinatorId) else {
            return nil
        }

        cacheLock.withLock { state in
            state.membersByPath[path] = CachedMembersEntry(
                stamp: stamp,
                title: parsed.title,
                rawMembers: parsed.rawMembers
            )
            state.membersLRU.removeAll { $0 == path }
            state.membersLRU.append(path)
            while state.membersLRU.count > Self.maxCachedSwarms {
                let evicted = state.membersLRU.removeFirst()
                state.membersByPath.removeValue(forKey: evicted)
            }
        }
        return parsed
    }

    func parseMembersJSON(
        _ data: Data,
        coordinatorId: String
    ) -> (title: String, rawMembers: [RawMemberSpec])? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let membersDict = root["members"] as? [String: [String: Any]] else {
            return nil
        }

        let title = (root["title"] as? String) ?? ""
        var rawMembers: [RawMemberSpec] = []
        rawMembers.reserveCapacity(membersDict.count)

        for (name, info) in membersDict {
            rawMembers.append(parseSingleMember(name: name, info: info, coordinatorId: coordinatorId))
        }

        rawMembers.sort { lhs, rhs in
            if lhs.role == "coordinator", rhs.role != "coordinator" { return true }
            if lhs.role != "coordinator", rhs.role == "coordinator" { return false }
            return lhs.name < rhs.name
        }
        return (title, rawMembers)
    }

    func parseSingleMember(
        name: String,
        info: [String: Any],
        coordinatorId: String
    ) -> RawMemberSpec {
        let convId = (info["conversation_id"] as? String)
            ?? (info["conversationId"] as? String)
            ?? ""
        let fallbackRole = (convId == coordinatorId || name == "coordinator") ? "coordinator" : "worker"
        let role = (info["role"] as? String) ?? fallbackRole
        let phase = (info["phase"] as? String) ?? ""
        let wakeMode = (info["wake_mode"] as? String)
            ?? (info["desired_state"] as? String)
            ?? ""
        let lastReadSeq = (info["last_read_seq"] as? Int)
            ?? (info["lastReadSeq"] as? Int)
            ?? 0
        let killed = (info["killed"] as? Bool) ?? false

        return RawMemberSpec(
            name: name,
            conversationId: convId,
            role: role,
            phase: phase,
            wakeMode: wakeMode,
            lastReadSeq: lastReadSeq,
            killed: killed
        )
    }

    func resolveMemberSnapshots(
        rawMembers: [RawMemberSpec],
        summaryStatuses: [String: ConversationSummaryRunStatus]
    ) -> [SwarmMemberSnapshot] {
        rawMembers.map { raw in
            let isKilled = raw.killed || raw.phase.uppercased() == "KILLED"
            let activity: SwarmMemberActivity
            if isKilled {
                activity = .killed
            } else {
                let summary = summaryStatuses[raw.conversationId]
                let summaryWorking: Bool
                if raw.role == "coordinator" {
                    // 子 worker 运行时宿主会将父会话标为 not_fully_idle=1，coordinator 仅以 RUNNING 判断自身是否在运行
                    summaryWorking = summary.map {
                        !$0.killed && $0.status == "CASCADE_RUN_STATUS_RUNNING"
                    } ?? false
                } else {
                    summaryWorking = summary.map {
                        !$0.killed && ($0.status == "CASCADE_RUN_STATUS_RUNNING" || $0.notFullyIdle)
                    } ?? false
                }
                let wakeWorking = raw.wakeMode.lowercased() == "working"
                activity = (wakeWorking || summaryWorking) ? .working : .waiting
            }
            return SwarmMemberSnapshot(
                name: raw.name,
                conversationId: raw.conversationId,
                role: raw.role,
                activity: activity,
                lastReadSeq: raw.lastReadSeq,
                isKilled: isKilled
            )
        }
    }

    func resolveRootParentConversationId(
        for conversationId: String,
        summaryStatuses: [String: ConversationSummaryRunStatus]
    ) -> String {
        var current = conversationId
        var visited: Set<String> = [current]
        for _ in 0 ..< 6 {
            guard let parentId = summaryStatuses[current]?.parentConversationId,
                  !parentId.isEmpty,
                  ConversationSQLiteReader.isValidConversationId(parentId),
                  visited.insert(parentId).inserted else {
                break
            }
            current = parentId
        }
        return current
    }

    func detectSubagents(
        conversationId: String,
        summaryStatuses: [String: ConversationSummaryRunStatus]
    ) -> SwarmSessionSnapshot? {
        let rootId = resolveRootParentConversationId(for: conversationId, summaryStatuses: summaryStatuses)
        let isViewingSubagent = rootId != conversationId
        let children = summaryStatuses
            .filter { $0.value.parentConversationId == rootId && isSummaryWorking($0.value) }
            .sorted { lhs, rhs in
                if lhs.value.lastModifiedSec != rhs.value.lastModifiedSec {
                    return lhs.value.lastModifiedSec > rhs.value.lastModifiedSec
                }
                return lhs.key < rhs.key
            }
        let viewingWorking = isViewingSubagent && isSummaryWorking(summaryStatuses[conversationId])
        if isViewingSubagent {
            guard !children.isEmpty || viewingWorking else { return nil }
        } else {
            guard !children.isEmpty else { return nil }
        }

        let coordStatus = summaryStatuses[rootId]
        let coordName = (coordStatus?.agentName.isEmpty == false) ? coordStatus!.agentName : "coordinator"
        let coordWorking = coordStatus.map { !$0.killed && $0.status == "CASCADE_RUN_STATUS_RUNNING" } ?? false

        var members: [SwarmMemberSnapshot] = [
            SwarmMemberSnapshot(
                name: coordName,
                conversationId: rootId,
                role: "coordinator",
                activity: coordWorking ? .working : .waiting
            )
        ]
        appendSubagentWorkers(
            to: &members,
            children: children,
            viewingConversationId: isViewingSubagent ? conversationId : nil,
            summaryStatuses: summaryStatuses
        )
        return SwarmSessionSnapshot(
            mode: .subagents,
            coordinatorConversationId: rootId,
            title: "",
            members: members
        )
    }

    func appendSubagentWorkers(
        to members: inout [SwarmMemberSnapshot],
        children: [(key: String, value: ConversationSummaryRunStatus)],
        viewingConversationId: String?,
        summaryStatuses: [String: ConversationSummaryRunStatus]
    ) {
        var usedNames: Set<String> = Set(members.map(\.name))
        var appendedIds: Set<String> = []
        for (childId, childStatus) in children {
            let finalName = allocateSubagentName(rawName: childStatus.agentName, childId: childId, usedNames: &usedNames)
            members.append(
                SwarmMemberSnapshot(
                    name: finalName,
                    conversationId: childId,
                    role: "worker",
                    activity: isSummaryWorking(childStatus) ? .working : .waiting
                )
            )
            appendedIds.insert(childId)
        }
        if let viewingId = viewingConversationId,
           !appendedIds.contains(viewingId),
           let viewingStatus = summaryStatuses[viewingId],
           !viewingStatus.killed {
            let finalName = allocateSubagentName(rawName: viewingStatus.agentName, childId: viewingId, usedNames: &usedNames)
            members.append(
                SwarmMemberSnapshot(
                    name: finalName,
                    conversationId: viewingId,
                    role: "worker",
                    activity: isSummaryWorking(viewingStatus) ? .working : .waiting
                )
            )
        }
    }

    func isSummaryWorking(_ status: ConversationSummaryRunStatus?) -> Bool {
        guard let status, !status.killed else { return false }
        return status.status == "CASCADE_RUN_STATUS_RUNNING"
    }

    func allocateSubagentName(
        rawName: String,
        childId: String,
        usedNames: inout Set<String>
    ) -> String {
        let baseName = rawName.isEmpty ? "subagent-\(String(childId.prefix(6)))" : rawName
        var finalName = baseName
        var suffix = 2
        while usedNames.contains(finalName) {
            finalName = "\(baseName)-\(suffix)"
            suffix += 1
        }
        usedNames.insert(finalName)
        return finalName
    }
}
