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

/// 单次后台重型安全复审日志事件（按文件增量读取解析）
public struct BackgroundAuditEvent: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let monitorName: String
    public let trajectoryChars: Int
    public let estimatedTokens: Int
    public let stepNumber: Int?
    public let reasonSummary: String?
    public var modelName: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        monitorName: String,
        trajectoryChars: Int,
        estimatedTokens: Int,
        stepNumber: Int? = nil,
        reasonSummary: String? = nil,
        modelName: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.monitorName = monitorName
        self.trajectoryChars = trajectoryChars
        self.estimatedTokens = estimatedTokens
        self.stepNumber = stepNumber
        self.reasonSummary = reasonSummary
        self.modelName = modelName
    }
}

/// 后台安检消耗预警触发阈值配置
public struct BackgroundAuditAlertConfig: Codable, Equatable, Sendable {
    /// 冷启动防误报底线：至少触发 2 次重型复审
    public static let minEventCount = 2
    /// 冷启动防误报底线：至少累计估算 150K tokens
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

    public static let empty = BackgroundAuditSessionSummary(
        conversationId: "",
        events: [],
        totalEstimatedTokens: 0,
        mainSessionTokens: 0,
        shareRatio: 0,
        level: .none,
        isMuted: false,
        latestReason: nil
    )

    public init(
        conversationId: String,
        events: [BackgroundAuditEvent],
        totalEstimatedTokens: Int,
        mainSessionTokens: Int,
        shareRatio: Double,
        level: BackgroundAuditAlertLevel,
        isMuted: Bool,
        latestReason: String?
    ) {
        self.conversationId = conversationId
        self.events = events
        self.totalEstimatedTokens = totalEstimatedTokens
        self.mainSessionTokens = mainSessionTokens
        self.shareRatio = shareRatio
        self.level = level
        self.isMuted = isMuted
        self.latestReason = latestReason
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

    /// 结合事件列表、主会话消耗、配置与静音状态计算当前会话安检告警汇总
    public static func evaluate(
        conversationId: String,
        events: [BackgroundAuditEvent],
        mainSessionTokens: Int,
        config: BackgroundAuditAlertConfig,
        isMuted: Bool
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
                latestReason: nil
            )
        }

        let totalAuditTokens = events.reduce(0) { $0 + max(0, $1.estimatedTokens) }
        let safeMainTokens = max(0, mainSessionTokens)
        let denominator = safeMainTokens + totalAuditTokens
        let shareRatio = denominator > 0 ? min(max(Double(totalAuditTokens) / Double(denominator), 0), 1) : 0
        let latestReason = events.reversed().compactMap(\.reasonSummary).first

        let level: BackgroundAuditAlertLevel
        if !config.isEnabled {
            level = .silent
        } else if events.count < BackgroundAuditAlertConfig.minEventCount
                    || totalAuditTokens < BackgroundAuditAlertConfig.minEstimatedTokens {
            level = .silent
        } else {
            let warningShare = Double(max(1, config.shareThresholdPercent)) / 100.0
            let warningTokens = max(1, config.tokenThresholdK) * 1000
            let criticalTokens = warningTokens * 2

            if shareRatio >= BackgroundAuditAlertConfig.criticalShareRatio || totalAuditTokens >= criticalTokens {
                level = .critical
            } else if shareRatio >= warningShare || totalAuditTokens >= warningTokens {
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
            latestReason: latestReason
        )
    }
}
