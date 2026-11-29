import AgyPulseCore
import Foundation

/// OverlayViewModel 的后台安检消耗监听、会话归因、水滴弹窗控制与设置同步扩展
public extension OverlayViewModel {
    private static let maxCachedAuditSessions = 5
    private static let maxEventsPerAuditSession = 50
    private static let previewSessionId = "__audit_preview__"

    /// 当前生效的后台安检汇总（设置页预览优先于真实会话日志）
    var effectiveAuditSummary: BackgroundAuditSessionSummary {
        auditPreviewSummary ?? auditSummary
    }

    /// 是否应当在水滴上方弹出高耗警示卡（展开大面板时不弹，同级已处理或已静音时不弹）
    var shouldShowDropletAuditPopup: Bool {
        let active = effectiveAuditSummary
        guard !stateMachine.isExpanded,
              active.shouldShowDropletPopup,
              !active.conversationId.isEmpty else {
            return false
        }
        return dismissedAuditPopupLevelBySession[active.conversationId] != active.level
    }

    /// 点击水滴上方警示卡「查看详情」：记录同级不再复弹、默认展开大面板内明细并打开大面板
    func openAuditDetailsFromDropletPopup() {
        let active = effectiveAuditSummary
        if !active.conversationId.isEmpty {
            dismissedAuditPopupLevelBySession[active.conversationId] = active.level
        }
        isAuditCardExpandedInHUD = true
        expandDetails()
    }

    /// 点击「本会话不再提醒」：预览态直接退出预览，真实会话则加入静音列表
    func muteAuditAlertForCurrentSession() {
        if auditPreviewSummary != nil {
            clearAuditAlertPreview()
            return
        }
        let convId = snapshot.conversationId
        guard !convId.isEmpty else { return }
        mutedAuditSessionIds.insert(convId)
        recomputeAuditSummary()
    }

    /// 在展开大面板内切换当前会话的静音/恢复状态
    func toggleMuteAuditAlertForCurrentSession() {
        if auditPreviewSummary != nil {
            clearAuditAlertPreview()
            return
        }
        let convId = snapshot.conversationId
        guard !convId.isEmpty else { return }
        if mutedAuditSessionIds.contains(convId) {
            mutedAuditSessionIds.remove(convId)
        } else {
            mutedAuditSessionIds.insert(convId)
        }
        recomputeAuditSummary()
    }

    /// 切换大面板内后台安检卡的展开/收起状态
    func toggleAuditCardExpandedInHUD() {
        isAuditCardExpandedInHUD.toggle()
    }

    /// 切换是否启用小球上方后台安检高耗提醒
    func setBackgroundAuditAlertEnabled(_ enabled: Bool) {
        guard dropletPreferences.backgroundAuditAlertEnabled != enabled else { return }
        dropletPreferences.backgroundAuditAlertEnabled = enabled
        preferencesStore.save(dropletPreferences)
        recomputeAuditSummary()
    }

    /// 更新后台安检占比红线（10 / 20 / 30）
    func setBackgroundAuditShareThresholdPercent(_ percent: Int) {
        let clamped = DropletDisplayPreferences.clampAuditShareThreshold(percent)
        guard dropletPreferences.backgroundAuditShareThresholdPercent != clamped else { return }
        dropletPreferences.backgroundAuditShareThresholdPercent = clamped
        preferencesStore.save(dropletPreferences)
        recomputeAuditSummary()
    }

    /// 更新后台安检绝对量红线（200 / 300 / 500，单位 K tokens）
    func setBackgroundAuditTokenThresholdK(_ tokensK: Int) {
        let clamped = DropletDisplayPreferences.clampAuditTokenThresholdK(tokensK)
        guard dropletPreferences.backgroundAuditTokenThresholdK != clamped else { return }
        dropletPreferences.backgroundAuditTokenThresholdK = clamped
        preferencesStore.save(dropletPreferences)
        recomputeAuditSummary()
    }

    /// 从设置页一键触发小球上方警示卡及大面板明细预览（不污染真实日志）
    func presentAuditAlertPreview(level: BackgroundAuditAlertLevel) {
        let targetLevel: BackgroundAuditAlertLevel = (level == .critical) ? .critical : .warning
        dismissedAuditPopupLevelBySession.removeValue(forKey: Self.previewSessionId)
        auditPreviewSummary = Self.makePreviewSummary(level: targetLevel)
        isAuditCardExpandedInHUD = true
        setManuallyHidden(false)
        if stateMachine.isExpanded {
            collapsePanel()
        }
    }

    /// 清除设置页触发的警示卡预览态，恢复真实会话数据
    func clearAuditAlertPreview() {
        auditPreviewSummary = nil
        dismissedAuditPopupLevelBySession.removeValue(forKey: Self.previewSessionId)
        recomputeAuditSummary()
    }
}

extension OverlayViewModel {
    /// 增量读取 `language_server.log` 新增事件并归因至当前活跃会话
    func pollBackgroundAuditLogIfNeeded() {
        let convId = snapshot.conversationId
        let newEvents = auditLogMonitor.pollNewEvents { [weak self] monitorName, modelName in
            self?.backfillAuditModelName(monitorName: monitorName, modelName: modelName)
        }

        if !convId.isEmpty, !newEvents.isEmpty {
            appendAuditEvents(newEvents, to: convId)
        }
        recomputeAuditSummary()
    }

    /// 依据当前会话统计与配置重算后台安检汇总，并同步大面板默认展开态
    func recomputeAuditSummary() {
        let convId = snapshot.conversationId
        guard !convId.isEmpty else {
            if auditSummary != .empty {
                auditSummary = .empty
            }
            isAuditCardExpandedInHUD = false
            lastAuditExpandedSessionKey = nil
            return
        }

        let prevLevel = auditSummary.level
        let events = auditEventsBySession[convId] ?? []
        let mainTokens = BackgroundAuditAlertEvaluator.computeMainSessionTokens(summary: snapshot.stats.summary)
        let nextSummary = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: convId,
            events: events,
            mainSessionTokens: mainTokens,
            config: dropletPreferences.backgroundAuditAlertConfig,
            isMuted: mutedAuditSessionIds.contains(convId)
        )

        if auditSummary != nextSummary {
            auditSummary = nextSummary
        }

        let switchedSession = lastAuditExpandedSessionKey != convId
        lastAuditExpandedSessionKey = convId
        if switchedSession {
            isAuditCardExpandedInHUD = (nextSummary.level == .warning || nextSummary.level == .critical)
        } else if prevLevel < .warning && (nextSummary.level == .warning || nextSummary.level == .critical) {
            isAuditCardExpandedInHUD = true
        }
    }

    /// 将后台安检告警等级叠加到水滴外环颜色上，仅向上升级、不降级原有上下文告警
    func applyingAuditSeverityIfNeeded(to base: MiniDotRingDisplay) -> MiniDotRingDisplay {
        let active = effectiveAuditSummary
        guard active.shouldShowDropletPopup else { return base }
        let targetSeverity: ContextRingSeverity
        switch active.level {
        case .critical:
            targetSeverity = .critical
        case .warning:
            targetSeverity = base.severity == .critical ? .critical : .elevated
        case .none, .silent:
            return base
        }
        guard targetSeverity != base.severity else { return base }
        return MiniDotRingDisplay(
            contextRatio: base.contextRatio,
            contextCapTokens: base.contextCapTokens,
            severity: targetSeverity,
            primaryText: base.primaryText,
            unitText: base.unitText,
            activityState: base.activityState,
            isAnimatedPulse: base.isAnimatedPulse
        )
    }

    static func makePreviewSummary(level: BackgroundAuditAlertLevel) -> BackgroundAuditSessionSummary {
        level == .critical ? makeCriticalPreviewSummary() : makeWarningPreviewSummary()
    }

    private static func makeCriticalPreviewSummary() -> BackgroundAuditSessionSummary {
        let now = Date()
        let latestReason = L10n.tr(
            "高频 SSH 容器巡检 / 读取本地配置",
            en: "Frequent SSH container checks / local config read"
        )
        let remoteReason = L10n.tr("SSH/远程主机操作", en: "SSH / remote host action")
        let events = (1...8).map { idx in
            BackgroundAuditEvent(
                timestamp: now.addingTimeInterval(Double((idx - 8) * 45)),
                monitorName: "policy_review",
                trajectoryChars: 296_000,
                estimatedTokens: 92_500,
                stepNumber: idx * 3,
                reasonSummary: idx >= 7 ? latestReason : remoteReason
            )
        }
        return BackgroundAuditSessionSummary(
            conversationId: previewSessionId,
            events: events,
            totalEstimatedTokens: 740_000,
            mainSessionTokens: 535_000,
            shareRatio: 0.58,
            level: .critical,
            isMuted: false,
            latestReason: latestReason
        )
    }

    private static func makeWarningPreviewSummary() -> BackgroundAuditSessionSummary {
        let now = Date()
        let latestReason = L10n.tr(
            "SSH/远程主机操作 / 读取本地配置或监控日志",
            en: "SSH / remote host action / local config or log read"
        )
        let events = [
            BackgroundAuditEvent(
                timestamp: now.addingTimeInterval(-420),
                monitorName: "policy_review",
                trajectoryChars: 310_400,
                estimatedTokens: 97_000,
                stepNumber: 6,
                reasonSummary: L10n.tr("凭据/密钥访问", en: "Credential / key access")
            ),
            BackgroundAuditEvent(
                timestamp: now.addingTimeInterval(-180),
                monitorName: "policy_review",
                trajectoryChars: 307_200,
                estimatedTokens: 96_000,
                stepNumber: 9,
                reasonSummary: L10n.tr("SSH/远程主机操作", en: "SSH / remote host action")
            ),
            BackgroundAuditEvent(
                timestamp: now,
                monitorName: "policy_review",
                trajectoryChars: 294_400,
                estimatedTokens: 92_000,
                stepNumber: 12,
                reasonSummary: latestReason
            ),
        ]
        return BackgroundAuditSessionSummary(
            conversationId: previewSessionId,
            events: events,
            totalEstimatedTokens: 285_000,
            mainSessionTokens: 552_000,
            shareRatio: 0.34,
            level: .warning,
            isMuted: false,
            latestReason: latestReason
        )
    }

    private func appendAuditEvents(_ events: [BackgroundAuditEvent], to conversationId: String) {
        var list = auditEventsBySession[conversationId] ?? []
        list.append(contentsOf: events)
        if list.count > Self.maxEventsPerAuditSession {
            list = Array(list.suffix(Self.maxEventsPerAuditSession))
        }
        auditEventsBySession[conversationId] = list
        touchAuditSessionLRU(conversationId)
    }

    private func touchAuditSessionLRU(_ conversationId: String) {
        auditSessionLRUOrder.removeAll { $0 == conversationId }
        auditSessionLRUOrder.append(conversationId)
        while auditSessionLRUOrder.count > Self.maxCachedAuditSessions {
            let evicted = auditSessionLRUOrder.removeFirst()
            auditEventsBySession.removeValue(forKey: evicted)
            dismissedAuditPopupLevelBySession.removeValue(forKey: evicted)
        }
    }

    private func backfillAuditModelName(monitorName: String, modelName: String) {
        let convId = snapshot.conversationId
        guard !convId.isEmpty, var list = auditEventsBySession[convId] else { return }
        if let idx = list.lastIndex(where: { $0.monitorName == monitorName && $0.modelName == nil }) {
            list[idx].modelName = modelName
            auditEventsBySession[convId] = list
        }
    }
}
