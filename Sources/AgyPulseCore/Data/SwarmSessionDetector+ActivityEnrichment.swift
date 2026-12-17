import Foundation

/// Swarm 成员实时动作语义映射与只读状态补全扩展
extension SwarmSessionDetector {
    private static let maxEnrichedWorkingMembers = 6
    private static let maxWorkLabelLength = 24

    /// 全员均为 waiting/IDLE 且各活动时间戳均超过静默宽限期（15 分钟）时收敛历史 Swarm，避免永久亮车
    func isStaleIdleNativeSwarm(
        members: [SwarmMemberSnapshot],
        boardEvents: [SwarmInteractionEvent],
        swarmDir: URL,
        summaryStatuses: [String: ConversationSummaryRunStatus]
    ) -> Bool {
        guard !members.contains(where: { $0.activity == .working }) else {
            return false
        }
        let membersMtime = FastFileStat.modificationSec(
            path: swarmDir.appendingPathComponent("members.json", isDirectory: false).path
        )
        let boardMtime = FastFileStat.modificationSec(
            path: swarmDir.appendingPathComponent("board.jsonl", isDirectory: false).path
        )
        let maxEventSec = boardEvents.map(\.timestampSec).max() ?? 0
        let maxSummarySec = members
            .filter { !$0.isKilled }
            .compactMap { summaryStatuses[$0.conversationId]?.lastModifiedSec }
            .max() ?? 0
        let latestActivitySec = max(max(membersMtime, boardMtime), max(maxEventSec, maxSummarySec))
        guard latestActivitySec > 0 else { return false }
        return (nowProvider().timeIntervalSince1970 - latestActivitySec) > Self.idleSwarmGracePeriodSec
    }

    /// 将单成员的运行时状态、SQLite 尾行活动与留言板短句映射为聚光灯语义分类和标牌文案
    public static func resolveWorkStatus(
        activity: SwarmMemberActivity,
        liveActivity: LiveActivity?,
        fallbackBrief: String
    ) -> (kind: SwarmMemberWorkKind, label: String) {
        guard activity == .working else {
            return (.idle, "")
        }

        if let liveActivity {
            switch liveActivity.state {
            case .tool:
                return resolveToolWorkStatus(liveActivity: liveActivity)
            case .streaming:
                return (.streaming, L10n.tr("流式输出", en: "Streaming"))
            case .compacting:
                return (.tool, L10n.tr("压缩上下文", en: "Compacting"))
            case .thinking:
                return (.thinking, L10n.tr("思考规划", en: "Thinking"))
            case .idle:
                break
            }
        }

        let cleanBrief = ToolActionFormatter.cleanOneLine(fallbackBrief, maxLen: maxWorkLabelLength)
        if !cleanBrief.isEmpty {
            return (.thinking, cleanBrief)
        }
        return (.streaming, L10n.tr("处理任务", en: "Working"))
    }

    /// 仅对活跃中的 Swarm 成员执行只读尾行探针补全（当前聚焦会话直接复用已有 LiveActivity 零额外 I/O）
    public static func enrichMemberWorkStatuses(
        in snapshot: SwarmSessionSnapshot,
        activeConversationId: String,
        activeLiveActivity: LiveActivity,
        summaryStatuses: [String: ConversationSummaryRunStatus],
        probe: (String, ConversationSummaryRunStatus?) -> LiveActivity?
    ) -> SwarmSessionSnapshot {
        var updated = snapshot
        var probedCount = 0

        for idx in updated.members.indices {
            let member = updated.members[idx]
            guard !member.isKilled && member.activity == .working else {
                updated.members[idx].workKind = .idle
                updated.members[idx].workLabel = ""
                continue
            }
            guard probedCount < maxEnrichedWorkingMembers else {
                updated.members[idx].workKind = .streaming
                updated.members[idx].workLabel = L10n.tr("处理任务", en: "Working")
                continue
            }
            probedCount += 1

            let live: LiveActivity?
            if !activeConversationId.isEmpty && member.conversationId == activeConversationId {
                live = activeLiveActivity
            } else if !member.conversationId.isEmpty {
                live = probe(member.conversationId, summaryStatuses[member.conversationId])
            } else {
                live = nil
            }

            let brief = latestBriefForMember(member.name, in: snapshot.recentInteractions)
            let resolved = resolveWorkStatus(
                activity: member.activity,
                liveActivity: live,
                fallbackBrief: brief
            )
            updated.members[idx].workKind = resolved.kind
            updated.members[idx].workLabel = resolved.label
        }
        return updated
    }
}

private extension SwarmSessionDetector {
    static func resolveToolWorkStatus(liveActivity: LiveActivity) -> (kind: SwarmMemberWorkKind, label: String) {
        let target = liveActivity.actionTarget ?? ""
        guard let kind = liveActivity.actionKind else {
            return (.tool, compactLabel(prefix: L10n.tr("工具", en: "Tool"), target: target))
        }
        let mapped = toolActionMapping(for: kind)
        return (mapped.workKind, compactLabel(prefix: mapped.prefix, target: target))
    }

    static func toolActionMapping(for actionKind: ToolActionKind) -> (workKind: SwarmMemberWorkKind, prefix: String) {
        let map: [ToolActionKind: (SwarmMemberWorkKind, String)] = [
            .reply: (.blocked, L10n.tr("待确认", en: "Confirm")),
            .read: (.reading, L10n.tr("读取", en: "Read")),
            .edit: (.streaming, L10n.tr("编辑", en: "Edit")),
            .write: (.streaming, L10n.tr("写入", en: "Write")),
            .cmd: (.tool, L10n.tr("终端", en: "Shell")),
            .mcp: (.tool, "MCP"),
            .web: (.tool, L10n.tr("搜索", en: "Web")),
            .agent: (.tool, L10n.tr("协同", en: "Agent")),
            .plugin: (.tool, L10n.tr("插件", en: "Plugin")),
            .think: (.thinking, L10n.tr("思考", en: "Think")),
            .tool: (.tool, L10n.tr("工具", en: "Tool"))
        ]
        return map[actionKind] ?? (.tool, L10n.tr("工具", en: "Tool"))
    }

    static func compactLabel(prefix: String, target: String) -> String {
        let cleanTarget = ToolActionFormatter.cleanOneLine(target, maxLen: 18)
        if cleanTarget.isEmpty {
            return prefix
        }
        return ToolActionFormatter.cleanOneLine("\(prefix) \(cleanTarget)", maxLen: maxWorkLabelLength)
    }

    static func latestBriefForMember(
        _ memberName: String,
        in interactions: [SwarmInteractionEvent]
    ) -> String {
        for event in interactions.reversed() where !event.summaryText.isEmpty {
            if event.targets.contains(memberName) || event.sender == memberName {
                return event.summaryText
            }
        }
        return ""
    }
}
