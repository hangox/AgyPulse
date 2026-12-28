import Foundation

/// 步骤播报队列解析结果：包含当前应展示的微条及下一次到期推进的唤醒延时
public struct DropletTaskHintResolution: Equatable, Sendable {
    public let hint: DropletTaskHint?
    public let nextWakeDelaySec: Double?

    public init(hint: DropletTaskHint?, nextWakeDelaySec: Double?) {
        self.hint = hint
        self.nextWakeDelaySec = nextWakeDelaySec
    }
}

/// 水滴头顶极简任务微条的步骤时间轴动作播报队列协调器（无 UI 依赖，纯状态机）
public struct DropletTaskHintFeedCoordinator: Sendable {
    /// 防积压上限：单波爆发超出 5 条时保留最新 5 条动作
    public static let maxQueueLength = 5
    /// 队列仍有后续动作等待时，每条动作的停留时长（秒）
    public static let queuedPaceHoldSec: Double = 2.0
    /// 队列仅剩当前这一条动作时，保底停留时长（秒，到期后自然淡出）
    public static let singleItemHoldSec: Double = 6.0
    /// 切换会话后浮现的切会话微胶囊停留时长（秒）
    public static let sessionSwitchHoldSec: Double = 1.8

    private var trackedConversationId: String = ""
    private var hasSeededWatermark: Bool = false
    private var watermarkStepIdx: Int = -1
    private var watermarkActionCountInLatestStep: Int = 0
    private var queue: [DropletTaskHint] = []
    private var currentQueuedHint: DropletTaskHint?
    private var currentHintShownAtSec: Double = 0
    private var activeSessionSwitchHint: DropletTaskHint?
    private var activeSessionSwitchKey: String?
    private var activeSessionSwitchToken: Int = 0
    private var activeSessionSwitchHoldSec: Double? = DropletTaskHintFeedCoordinator.sessionSwitchHoldSec
    private var sessionSwitchHintExpiresAtSec: Double?
    private var activeSessionSwitchBaselineStepIdx: Int?

    public init() {}

    /// 队列或定时停留中的切会话微胶囊是否仍在活跃倒计时（常驻待发消息的 Recap 不拉高轮询频率）
    public var hasPendingOrActiveFeed: Bool {
        currentQueuedHint != nil
            || !queue.isEmpty
            || (activeSessionSwitchHint != nil && sessionSwitchHintExpiresAtSec != nil)
    }

    /// 吸收最新遥测快照：首次或切会话仅对齐水位线不回放历史，之后提取增量步骤与动作写入队列
    public mutating func ingest(stats: ConversationStatsSnapshot) {
        guard stats.exists, !stats.conversationId.isEmpty else {
            resetTracking(conversationId: "")
            return
        }

        if stats.conversationId != trackedConversationId || !hasSeededWatermark {
            resetTracking(conversationId: stats.conversationId)
            hasSeededWatermark = true
            seedWatermark(to: stats.steps.last)
            return
        }

        guard let latestStep = stats.steps.last else {
            if watermarkStepIdx >= 0 {
                seedWatermark(to: nil)
                clearActiveFeed()
            }
            return
        }

        // 若数据库回滚或重排导致步骤号倒退，对齐最新水位线并丢弃旧队列
        if latestStep.idx < watermarkStepIdx {
            seedWatermark(to: latestStep)
            clearActiveFeed()
            return
        }

        if latestStep.idx == watermarkStepIdx, latestStep.actions.count < watermarkActionCountInLatestStep {
            watermarkActionCountInLatestStep = latestStep.actions.count
        }

        let incoming = collectIncomingHints(from: stats.steps)
        let didAdvanceStep = latestStep.idx > watermarkStepIdx
        seedWatermark(to: latestStep)
        if didAdvanceStep || !incoming.isEmpty {
            clearSessionSwitchHint()
        }
        guard !incoming.isEmpty else { return }

        queue.append(contentsOf: incoming)
        if queue.count > Self.maxQueueLength {
            queue = Array(queue.suffix(Self.maxQueueLength))
        }
    }

    /// 当用户切换至新会话时触发切换微胶囊或静态回顾卡（`holdSec == nil` 时常驻至发出第一条新消息）
    public mutating func triggerSessionSwitchHint(
        sessionKey: String,
        title: String,
        token: Int,
        nowSec: Double,
        recapPayload: DropletRecapPayload? = nil,
        holdSec: Double? = DropletTaskHintFeedCoordinator.sessionSwitchHoldSec,
        baselineStepIdx: Int? = nil
    ) {
        activeSessionSwitchKey = sessionKey
        activeSessionSwitchToken = token
        activeSessionSwitchBaselineStepIdx = baselineStepIdx.flatMap { $0 >= 0 ? $0 : nil }
        applySessionSwitchHoldTiming(holdSec: holdSec, nowSec: nowSec)
        activeSessionSwitchHint = Self.buildSessionSwitchHint(
            sessionKey: sessionKey,
            fallbackTitle: title,
            token: token,
            recapPayload: recapPayload,
            variantTag: recapPayload == nil ? nil : (recapPayload?.narrativeText != nil ? "ai" : "local")
        )
    }

    /// 延迟启动前重新核对卡片，避免用户关闭、同会话重入或定时到期后才唤醒推理进程。
    public mutating func needsRecapGeneration(sessionKey: String, token: Int, nowSec: Double) -> Bool {
        expireSessionSwitchHintIfNeeded(at: nowSec)
        return activeSessionSwitchKey == sessionKey && activeSessionSwitchToken == token
            && activeSessionSwitchHint?.recapPayload?.isLoading == true
    }

    /// 异步 Recap 总结完成后，若用户仍停留在同一切换会话回顾卡片上，原地平滑升级并按策略更新停留计时
    public mutating func updateSessionSwitchHintIfMatching(
        sessionKey: String,
        recapPayload: DropletRecapPayload,
        holdSec: Double?,
        nowSec: Double
    ) {
        guard activeSessionSwitchHint != nil,
              activeSessionSwitchKey == sessionKey else {
            return
        }
        applySessionSwitchHoldTiming(holdSec: holdSec, nowSec: nowSec)
        activeSessionSwitchHint = Self.buildSessionSwitchHint(
            sessionKey: sessionKey,
            fallbackTitle: recapPayload.title,
            token: activeSessionSwitchToken,
            recapPayload: recapPayload,
            variantTag: recapPayload.narrativeText != nil ? "ai" : "local"
        )
    }

    /// 用户主动关闭当前会话切换微胶囊/回顾卡，清理全部关联匹配状态以防异步总结完成后复活
    public mutating func dismissSessionSwitchHint() {
        clearSessionSwitchHint()
    }

    /// 结合当前时间戳、正在运行的活动与 UI 可见状态，决策头顶微条展示内容与下次唤醒间隔
    public mutating func resolve(
        activity: LiveActivity,
        nowSec: Double,
        isEnabled: Bool,
        isExpanded: Bool,
        isDragging: Bool
    ) -> DropletTaskHintResolution {
        guard isEnabled, !isExpanded, !isDragging else {
            clearActiveFeed()
            return DropletTaskHintResolution(hint: nil, nextWakeDelaySec: nil)
        }

        if activity.state != .idle {
            clearSessionSwitchHint()
        } else if let baseline = activeSessionSwitchBaselineStepIdx,
                  (activity.stepIdx ?? -1) > baseline || watermarkStepIdx > baseline {
            clearSessionSwitchHint()
        }
        advanceQueueIfExpired(at: nowSec)
        expireSessionSwitchHintIfNeeded(at: nowSec)

        if activity.state == .compacting {
            let compactHint = DropletTaskHintEvaluator.evaluate(
                activity: activity,
                isEnabled: true,
                isExpanded: false,
                isDragging: false
            )
            return DropletTaskHintResolution(hint: compactHint, nextWakeDelaySec: nil)
        }

        if let activeQueued = currentQueuedHint {
            let holdSec = queue.isEmpty ? Self.singleItemHoldSec : Self.queuedPaceHoldSec
            let remaining = max(0.05, holdSec - max(0, nowSec - currentHintShownAtSec))
            return DropletTaskHintResolution(hint: activeQueued, nextWakeDelaySec: remaining)
        }

        if activity.state != .idle {
            let liveHint = DropletTaskHintEvaluator.evaluate(
                activity: activity,
                isEnabled: true,
                isExpanded: false,
                isDragging: false
            )
            return DropletTaskHintResolution(hint: liveHint, nextWakeDelaySec: nil)
        }

        if let switchHint = activeSessionSwitchHint {
            let remaining = sessionSwitchHintExpiresAtSec.map { max(0.05, $0 - nowSec) }
            return DropletTaskHintResolution(hint: switchHint, nextWakeDelaySec: remaining)
        }

        // 回到空闲且播报队列耗时已满后自然淡出
        return DropletTaskHintResolution(hint: nil, nextWakeDelaySec: nil)
    }
}

private extension DropletTaskHintFeedCoordinator {
    mutating func resetTracking(conversationId: String) {
        trackedConversationId = conversationId
        hasSeededWatermark = false
        seedWatermark(to: nil)
        clearActiveFeed()
    }

    mutating func seedWatermark(to latestStep: StepMetrics?) {
        watermarkStepIdx = latestStep?.idx ?? -1
        watermarkActionCountInLatestStep = latestStep?.actions.count ?? 0
    }

    mutating func applySessionSwitchHoldTiming(holdSec: Double?, nowSec: Double) {
        if let holdSec {
            let clampedHold = max(0.5, holdSec)
            activeSessionSwitchHoldSec = clampedHold
            sessionSwitchHintExpiresAtSec = nowSec + clampedHold
        } else {
            activeSessionSwitchHoldSec = nil
            sessionSwitchHintExpiresAtSec = nil
        }
    }

    mutating func clearSessionSwitchHint() {
        activeSessionSwitchHint = nil
        activeSessionSwitchKey = nil
        activeSessionSwitchToken = 0
        activeSessionSwitchHoldSec = nil
        sessionSwitchHintExpiresAtSec = nil
        activeSessionSwitchBaselineStepIdx = nil
    }

    mutating func expireSessionSwitchHintIfNeeded(at nowSec: Double) {
        guard activeSessionSwitchHint != nil,
              let expiresAt = sessionSwitchHintExpiresAtSec,
              let holdSec = activeSessionSwitchHoldSec else {
            return
        }
        if nowSec >= expiresAt || (expiresAt - nowSec) > holdSec + 0.5 {
            clearSessionSwitchHint()
        }
    }

    static func buildSessionSwitchHint(
        sessionKey: String,
        fallbackTitle: String,
        token: Int,
        recapPayload: DropletRecapPayload?,
        variantTag: String?
    ) -> DropletTaskHint {
        if let recapPayload {
            let isNarrative = recapPayload.narrativeText != nil
            let badge = isNarrative
                ? L10n.tr("回顾", en: "Recap")
                : L10n.tr("切换", en: "Switched")
            let metaLine = "\(recapPayload.footerPrefix) · \(recapPayload.contextText)"
            let bodyText = recapPayload.narrativeText ?? recapPayload.title
            let keySuffix = variantTag.map { ":\($0)" } ?? ""
            return DropletTaskHint(
                symbolName: "arrow.triangle.2.circlepath",
                stepLabel: nil,
                actionKind: .reply,
                badge: badge,
                text: bodyText,
                countBadge: nil,
                trailingMetric: recapPayload.rightMeta,
                isStreamingSpeed: false,
                isRunningTool: false,
                isCompacting: false,
                isSessionSwitch: true,
                metaLine: metaLine,
                semanticKey: "switch:\(sessionKey):\(token)\(keySuffix)",
                recapPayload: recapPayload
            )
        }

        let cleanTitle = fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = cleanTitle.isEmpty ? L10n.tr("新会话", en: "New Session") : cleanTitle
        return DropletTaskHint(
            symbolName: "arrow.triangle.2.circlepath",
            stepLabel: nil,
            actionKind: .reply,
            badge: L10n.tr("切换", en: "Switched"),
            text: displayTitle,
            countBadge: nil,
            trailingMetric: nil,
            isStreamingSpeed: false,
            isRunningTool: false,
            isCompacting: false,
            isSessionSwitch: true,
            metaLine: nil,
            semanticKey: "switch:\(sessionKey):\(token)",
            recapPayload: nil
        )
    }

    mutating func clearActiveFeed() {
        queue.removeAll()
        currentQueuedHint = nil
        currentHintShownAtSec = 0
        clearSessionSwitchHint()
    }

    mutating func advanceQueueIfExpired(at nowSec: Double) {
        if currentQueuedHint != nil {
            let holdSec = queue.isEmpty ? Self.singleItemHoldSec : Self.queuedPaceHoldSec
            if nowSec < currentHintShownAtSec || (nowSec - currentHintShownAtSec >= holdSec) {
                currentQueuedHint = nil
            }
        }
        if currentQueuedHint == nil, !queue.isEmpty {
            currentQueuedHint = queue.removeFirst()
            currentHintShownAtSec = nowSec
        }
    }

    func collectIncomingHints(from steps: [StepMetrics]) -> [DropletTaskHint] {
        var incoming: [DropletTaskHint] = []
        for step in steps {
            if step.idx == watermarkStepIdx {
                if step.actions.count > watermarkActionCountInLatestStep {
                    incoming.append(
                        contentsOf: DropletTaskHintEvaluator.hints(
                            from: step,
                            startingActionIndex: watermarkActionCountInLatestStep
                        )
                    )
                }
            } else if step.idx > watermarkStepIdx {
                incoming.append(contentsOf: DropletTaskHintEvaluator.hints(from: step))
            }
        }
        return incoming
    }
}
