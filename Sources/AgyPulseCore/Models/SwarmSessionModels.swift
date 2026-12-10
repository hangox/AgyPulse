import Foundation

/// 多代理协同展示模式（原生 Swarm 团队 / 普通 invoke_subagent 子会话）
public enum SwarmSessionMode: String, Codable, Equatable, Sendable {
    case swarm
    case subagents
}

/// 协同成员实时活动状态
public enum SwarmMemberActivity: String, Codable, Equatable, Sendable {
    case working
    case waiting
    case killed
}

/// 协同成员运行时快照
public struct SwarmMemberSnapshot: Codable, Equatable, Sendable {
    public var name: String
    public var conversationId: String
    /// 成员角色（"coordinator" 或 "worker"）
    public var role: String
    public var activity: SwarmMemberActivity
    public var lastReadSeq: Int
    public var isKilled: Bool

    public init(
        name: String,
        conversationId: String,
        role: String,
        activity: SwarmMemberActivity,
        lastReadSeq: Int = 0,
        isKilled: Bool = false
    ) {
        self.name = name
        self.conversationId = conversationId
        self.role = role
        self.activity = activity
        self.lastReadSeq = lastReadSeq
        self.isKilled = isKilled
    }
}

/// Swarm 留言板交互事件分类
public enum SwarmInteractionKind: String, Codable, Equatable, Sendable {
    case directMessage
    case briefSpawn
    case broadcastAll
    case broadcast
}

/// 从 `board.jsonl` 解析出的单条协同交互事件
public struct SwarmInteractionEvent: Codable, Equatable, Sendable {
    public var seq: Int
    public var sender: String
    public var targets: [String]
    public var kind: SwarmInteractionKind
    public var timestampSec: Double
    public var isCompletionHint: Bool

    public init(
        seq: Int,
        sender: String,
        targets: [String] = [],
        kind: SwarmInteractionKind,
        timestampSec: Double = 0,
        isCompletionHint: Bool = false
    ) {
        self.seq = seq
        self.sender = sender
        self.targets = targets
        self.kind = kind
        self.timestampSec = timestampSec
        self.isCompletionHint = isCompletionHint
    }
}

/// 当前活跃会话关联的 Swarm / 子代理协同快照
public struct SwarmSessionSnapshot: Codable, Equatable, Sendable {
    public var mode: SwarmSessionMode
    public var coordinatorConversationId: String
    public var title: String
    public var members: [SwarmMemberSnapshot]
    public var recentInteractions: [SwarmInteractionEvent]
    public var latestSeq: Int

    public init(
        mode: SwarmSessionMode,
        coordinatorConversationId: String,
        title: String = "",
        members: [SwarmMemberSnapshot],
        recentInteractions: [SwarmInteractionEvent] = [],
        latestSeq: Int = 0
    ) {
        self.mode = mode
        self.coordinatorConversationId = coordinatorConversationId
        self.title = title
        self.members = members
        self.recentInteractions = recentInteractions
        self.latestSeq = latestSeq
    }
}
