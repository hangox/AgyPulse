import Foundation

/// 后台安检消耗预警级别
public enum BackgroundAuditAlertLevel: String, Codable, Equatable, Sendable, Comparable {
    case none
    case silent
    case warning
    case critical

    private var severityRank: Int {
        switch self {
        case .none: return 0
        case .silent: return 1
        case .warning: return 2
        case .critical: return 3
        }
    }

    public static func < (lhs: BackgroundAuditAlertLevel, rhs: BackgroundAuditAlertLevel) -> Bool {
        lhs.severityRank < rhs.severityRank
    }
}

/// 会话单个步骤的轻量级时间锚点与工具摘要（用于与后台安检日志做毫秒级对齐）
public struct SessionStepTimingAnchor: Equatable, Sendable {
    public let idx: Int
    public let stepType: Int
    public let createdAtSec: Double
    public let execStartSec: Double
    public let completedAtSec: Double
    public let actionBadge: String?
    public let actionSummary: String?

    public init(
        idx: Int,
        stepType: Int,
        createdAtSec: Double,
        execStartSec: Double,
        completedAtSec: Double,
        actionBadge: String? = nil,
        actionSummary: String? = nil
    ) {
        self.idx = idx
        self.stepType = stepType
        self.createdAtSec = createdAtSec
        self.execStartSec = execStartSec
        self.completedAtSec = completedAtSec
        self.actionBadge = actionBadge
        self.actionSummary = actionSummary
    }
}

/// 单次后台重型安全复审日志事件（按文件增量读取解析，支持毫秒级步骤对齐）
public struct BackgroundAuditEvent: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let monitorName: String
    public let trajectoryChars: Int
    public let estimatedTokens: Int
    public let stepNumber: Int?
    public let reasonSummary: String?
    public var modelName: String?
    /// 前置轻量初审开始时间戳（最贴近工具 step 执行起始时刻）
    public let precheckStartTime: Date?
    /// 重型复审结束时间戳
    public var completedAt: Date?
    /// 重型复审阻塞耗时（秒）
    public var durationSec: Double?
    /// 毫秒对齐命中的会话 SQLite 步骤序号
    public var matchedStepIdx: Int?
    /// 命中步骤对应的工具短徽章（如「终端」「编辑」）
    public var matchedActionBadge: String?
    /// 命中步骤对应的真实工具动作摘要
    public var matchedActionSummary: String?
    /// 是否由初审超时/失败兜底升级触发（parent failed, running it anyway）
    public let isFailOpenTimeout: Bool

    /// 优先展示对齐后的真实数据库步骤序号，否则回退日志提及的 Step 编号
    public var displayStepNumber: Int? {
        matchedStepIdx ?? stepNumber
    }

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        monitorName: String,
        trajectoryChars: Int,
        estimatedTokens: Int,
        stepNumber: Int? = nil,
        reasonSummary: String? = nil,
        modelName: String? = nil,
        precheckStartTime: Date? = nil,
        completedAt: Date? = nil,
        durationSec: Double? = nil,
        matchedStepIdx: Int? = nil,
        matchedActionBadge: String? = nil,
        matchedActionSummary: String? = nil,
        isFailOpenTimeout: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.monitorName = monitorName
        self.trajectoryChars = trajectoryChars
        self.estimatedTokens = estimatedTokens
        self.stepNumber = stepNumber
        self.reasonSummary = reasonSummary
        self.modelName = modelName
        self.precheckStartTime = precheckStartTime
        self.completedAt = completedAt
        self.durationSec = durationSec
        self.matchedStepIdx = matchedStepIdx
        self.matchedActionBadge = matchedActionBadge
        self.matchedActionSummary = matchedActionSummary
        self.isFailOpenTimeout = isFailOpenTimeout
    }

    /// 返回附加了会话步骤毫秒对齐结果的新事件实例
    public func attachingStepMatch(_ anchor: SessionStepTimingAnchor) -> BackgroundAuditEvent {
        var copy = self
        copy.matchedStepIdx = anchor.idx
        copy.matchedActionBadge = anchor.actionBadge
        copy.matchedActionSummary = anchor.actionSummary
        return copy
    }
}

/// 后台安检消耗预警触发阈值配置
public struct BackgroundAuditAlertConfig: Codable, Equatable, Sendable {
    /// 冷启动防误报底线：至少触发 2 次重型复审
    public static let minEventCount = 2
    /// 冷启动防误报底线：至少累计估算 150K tokens（保留给外部/设置提示兼容性）
    public static let minEstimatedTokens = 150_000
    /// 高危占比红线：安检消耗达到或超过本会话总计费量的 50%
    public static let criticalShareRatio = 0.50

    public var isEnabled: Bool
    public var shareThresholdPercent: Int
    public var tokenThresholdK: Int

    public static let `default` = BackgroundAuditAlertConfig(
        isEnabled: true,
        shareThresholdPercent: 20,
        tokenThresholdK: 300
    )

    public init(
        isEnabled: Bool = true,
        shareThresholdPercent: Int = 20,
        tokenThresholdK: Int = 300
    ) {
        self.isEnabled = isEnabled
        self.shareThresholdPercent = shareThresholdPercent
        self.tokenThresholdK = tokenThresholdK
    }
}

/// 当前会话的后台安检消耗汇总快照
public struct BackgroundAuditSessionSummary: Codable, Equatable, Sendable {
    public let conversationId: String
    public let events: [BackgroundAuditEvent]
    public let totalEstimatedTokens: Int
    public let mainSessionTokens: Int
    public let shareRatio: Double
    public let level: BackgroundAuditAlertLevel
    public let isMuted: Bool
    public let latestReason: String?
    public let quotaImpact: BackgroundAuditQuotaImpact?

    public static let empty = BackgroundAuditSessionSummary(
        conversationId: "",
        events: [],
        totalEstimatedTokens: 0,
        mainSessionTokens: 0,
        shareRatio: 0,
        level: .none,
        isMuted: false,
        latestReason: nil,
        quotaImpact: nil
    )

    public init(
        conversationId: String,
        events: [BackgroundAuditEvent],
        totalEstimatedTokens: Int,
        mainSessionTokens: Int,
        shareRatio: Double,
        level: BackgroundAuditAlertLevel,
        isMuted: Bool,
        latestReason: String?,
        quotaImpact: BackgroundAuditQuotaImpact? = nil
    ) {
        self.conversationId = conversationId
        self.events = events
        self.totalEstimatedTokens = totalEstimatedTokens
        self.mainSessionTokens = mainSessionTokens
        self.shareRatio = shareRatio
        self.level = level
        self.isMuted = isMuted
        self.latestReason = latestReason
        self.quotaImpact = quotaImpact
    }

    public var eventCount: Int {
        events.count
    }

    public var sharePercentInt: Int {
        Int((shareRatio * 100.0).rounded())
    }

    public var mainSharePercentInt: Int {
        max(0, 100 - sharePercentInt)
    }

    /// 累计后台安检实际阻塞总耗时（秒）
    public var totalDurationSec: Double {
        events.compactMap(\.durationSec).reduce(0, +)
    }

    /// 是否应当在水滴上方弹出警示卡
    public var shouldShowDropletPopup: Bool {
        !isMuted && (level == .warning || level == .critical)
    }

    /// 倒序返回最近若干条复审记录
    public func recentEvents(limit: Int = 3) -> [BackgroundAuditEvent] {
        guard limit > 0, !events.isEmpty else { return [] }
        return Array(events.suffix(limit).reversed())
    }
}

/// 后台安检消耗评估纯函数集合
public enum BackgroundAuditAlertEvaluator {
    /// 按字符数估算输入 tokens（中英混排与代码均值约 3.2 chars/token）
    public static func estimateTokens(fromChars chars: Int) -> Int {
        guard chars > 0 else { return 0 }
        return max(1, Int((Double(chars) / 3.2).rounded()))
    }

    /// 估算本会话主对话实际计费基准 tokens（折算缓存命中权重，避免单次缓存拉低占比）
    public static func computeMainSessionTokens(summary: ConversationSummaryMetrics) -> Int {
        let weighted = summary.sumInput + summary.sumOutput + (summary.sumCached / 10)
        return max(weighted, summary.latestContextTokens)
    }

    /// 安检估算总量与主会话占比中间快照
    public struct TotalsAndShare: Equatable, Sendable {
        public let totalAuditTokens: Int
        public let safeMainTokens: Int
        public let shareRatio: Double
    }

    /// 计算事件安检总估算量与占比
    public static func computeTotalsAndShare(
        events: [BackgroundAuditEvent],
        mainSessionTokens: Int
    ) -> TotalsAndShare {
        let totalAuditTokens = events.reduce(0) { $0 + max(0, $1.estimatedTokens) }
        let safeMainTokens = max(0, mainSessionTokens)
        let denominator = safeMainTokens + totalAuditTokens
        let shareRatio = denominator > 0
            ? min(max(Double(totalAuditTokens) / Double(denominator), 0), 1)
            : 0
        return TotalsAndShare(
            totalAuditTokens: totalAuditTokens,
            safeMainTokens: safeMainTokens,
            shareRatio: shareRatio
        )
    }

    /// 结合事件列表、主会话消耗、配置与静音状态计算当前会话安检告警汇总（双维度门禁：发生即记入详情，超标才告警）
    public static func evaluate(
        conversationId: String,
        events: [BackgroundAuditEvent],
        mainSessionTokens: Int,
        config: BackgroundAuditAlertConfig,
        isMuted: Bool,
        quotaImpact: BackgroundAuditQuotaImpact? = nil
    ) -> BackgroundAuditSessionSummary {
        guard !events.isEmpty else {
            return BackgroundAuditSessionSummary(
                conversationId: conversationId,
                events: [],
                totalEstimatedTokens: 0,
                mainSessionTokens: max(0, mainSessionTokens),
                shareRatio: 0,
                level: .none,
                isMuted: isMuted,
                latestReason: nil,
                quotaImpact: nil
            )
        }

        let totals = computeTotalsAndShare(events: events, mainSessionTokens: mainSessionTokens)
        let totalAuditTokens = totals.totalAuditTokens
        let safeMainTokens = totals.safeMainTokens
        let shareRatio = totals.shareRatio
        let latestReason = resolveLatestReadableReason(from: events)

        let level: BackgroundAuditAlertLevel
        if !config.isEnabled || events.count < BackgroundAuditAlertConfig.minEventCount {
            level = .silent
        } else {
            let warningShare = Double(max(1, config.shareThresholdPercent)) / 100.0
            let warningTokens = max(1, config.tokenThresholdK) * 1000
            let criticalTokens = warningTokens * 2

            let isCritical = (shareRatio >= BackgroundAuditAlertConfig.criticalShareRatio && totalAuditTokens >= warningTokens)
                || (shareRatio >= warningShare && totalAuditTokens >= criticalTokens)
            let isWarning = shareRatio >= warningShare && totalAuditTokens >= warningTokens

            if isCritical {
                level = .critical
            } else if isWarning {
                level = .warning
            } else {
                level = .silent
            }
        }

        return BackgroundAuditSessionSummary(
            conversationId: conversationId,
            events: events,
            totalEstimatedTokens: totalAuditTokens,
            mainSessionTokens: safeMainTokens,
            shareRatio: shareRatio,
            level: level,
            isMuted: isMuted,
            latestReason: latestReason,
            quotaImpact: quotaImpact
        )
    }

    private static func resolveLatestReadableReason(from events: [BackgroundAuditEvent]) -> String? {
        for event in events.reversed() {
            if let summary = event.matchedActionSummary, !summary.isEmpty {
                if let badge = event.matchedActionBadge, !badge.isEmpty {
                    return "[\(badge)] \(summary)"
                }
                return summary
            }
            if let reason = event.reasonSummary, !reason.isEmpty {
                return reason
            }
        }
        return nil
    }
}
