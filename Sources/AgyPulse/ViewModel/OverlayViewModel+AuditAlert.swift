import AgyPulseCore
import Foundation

/// OverlayViewModel 的后台安检消耗监听、毫秒级会话归因、水滴弹窗控制与设置同步扩展
public extension OverlayViewModel {
    private static let previewSessionId = "__audit_preview__"

    /// 当前生效的后台安检汇总（设置页预览优先于真实会话日志）
    var effectiveAuditSummary: BackgroundAuditSessionSummary {
        auditPreviewSummary ?? auditSummary
    }

    /// 是否应当在水滴上方弹出高耗警示卡（关闭水滴常驻时仅预览态允许；展开大面板、同级已处理或已静音时不弹）
    var shouldShowDropletAuditPopup: Bool {
        let active = effectiveAuditSummary
        guard isUnified || dropletPreferences.showDroplet || auditPreviewSummary != nil,
              isUnified || !stateMachine.isExpanded,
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
        if isUnified { dismissAllStatusBarDrawers(); return }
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
    /// 记录最新本地配额采样，有读数变更时刷新当前安检配额实测影响
    func recordAuditQuotaObservation(_ quotas: [QuotaBucket]) {
        guard auditQuotaTracker.record(quotas: quotas) else { return }
        auditQuotaRevision &+= 1
        if !snapshot.conversationId.isEmpty {
            recomputeAuditSummary()
        }
    }

    /// 增量读取 `language_server.log` 全量历史/新增事件并执行毫秒级会话步骤对齐
    func pollBackgroundAuditLogIfNeeded() {
        guard auditRead == nil else { return }
        let monitor = auditLogMonitor
        auditRead = Task.detached(priority: .utility) { [weak self, auditReadyAt] in
            try? await Task.sleep(until: auditReadyAt, clock: .continuous)
            guard !Task.isCancelled else { return }
            let result = monitor.pollAndSnapshot()
            await MainActor.run {
                guard !Task.isCancelled, let self else { return }
                self.auditRead = nil
                // 日志为全局数据，匹配时始终读取当前会话的锚点。
                self.cachedGlobalAuditEvents = result.events
                self.cachedAuditLogRevision = result.revision
                self.recomputeAuditSummary()
            }
        }
    }

    /// 依据当前会话步骤时间锚点、全局安检日志与阈值配置重算安检汇总，并同步大面板自动展开态
    func recomputeAuditSummary() {
        let convId = snapshot.conversationId
        guard !convId.isEmpty else {
            resetAuditSummaryState()
            return
        }

        let anchors = telemetryService.sqliteReader.stepTimingAnchors(for: convId)
        let isMuted = mutedAuditSessionIds.contains(convId)
        let evalKey = buildAuditEvalKey(convId: convId, anchors: anchors, isMuted: isMuted)
        guard evalKey != lastAuditEvalKey else { return }
        lastAuditEvalKey = evalKey

        let prevLevel = auditSummary.level
        let mainTokens = BackgroundAuditAlertEvaluator.computeMainSessionTokens(summary: snapshot.stats.summary)
        let matchedEvents = BackgroundAuditSessionMatcher.match(events: cachedGlobalAuditEvents, anchors: anchors)
        let totals = BackgroundAuditAlertEvaluator.computeTotalsAndShare(events: matchedEvents, mainSessionTokens: mainTokens)
        let quotaImpact = auditQuotaTracker.evaluate(
            events: matchedEvents,
            shareRatio: totals.shareRatio,
            totalAuditTokens: totals.totalAuditTokens,
            latestContextTokens: snapshot.stats.summary.latestContextTokens
        )
        let nextSummary = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: convId,
            events: matchedEvents,
            mainSessionTokens: mainTokens,
            config: dropletPreferences.backgroundAuditAlertConfig,
            isMuted: isMuted,
            quotaImpact: quotaImpact
        )
        if auditSummary != nextSummary {
            auditSummary = nextSummary
        }
        syncHUDCardExpansionState(convId: convId, prevLevel: prevLevel, nextLevel: nextSummary.level)
    }

    private func resetAuditSummaryState() {
        if auditSummary != .empty { auditSummary = .empty }
        isAuditCardExpandedInHUD = false
        lastAuditExpandedSessionKey = nil
        lastAuditEvalKey = nil
    }

    private func syncHUDCardExpansionState(
        convId: String,
        prevLevel: BackgroundAuditAlertLevel,
        nextLevel: BackgroundAuditAlertLevel
    ) {
        let switchedSession = lastAuditExpandedSessionKey != convId
        lastAuditExpandedSessionKey = convId
        if switchedSession {
            isAuditCardExpandedInHUD = (nextLevel == .warning || nextLevel == .critical)
        } else if prevLevel < .warning && (nextLevel == .warning || nextLevel == .critical) {
            isAuditCardExpandedInHUD = true
        }
    }

    private func buildAuditEvalKey(
        convId: String,
        anchors: [SessionStepTimingAnchor],
        isMuted: Bool
    ) -> String {
        let mainTokens = BackgroundAuditAlertEvaluator.computeMainSessionTokens(summary: snapshot.stats.summary)
        let latestContextTokens = snapshot.stats.summary.latestContextTokens
        let config = dropletPreferences.backgroundAuditAlertConfig
        let anchorTail = anchors.last.map { "\($0.idx):\($0.execStartSec):\($0.completedAtSec)" } ?? "none"
        return "\(convId)|rev=\(cachedAuditLogRevision)|qrev=\(auditQuotaRevision)"
            + "|ac=\(anchors.count)|at=\(anchorTail)|mt=\(mainTokens)|ctx=\(latestContextTokens)"
            + "|en=\(config.isEnabled)|sh=\(config.shareThresholdPercent)|tk=\(config.tokenThresholdK)|mu=\(isMuted)"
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
        let shellBadge = L10n.tr("终端", en: "Shell")
        let editBadge = L10n.tr("编辑", en: "Edit")
        let latestAction = "git push origin main"
        let events = (1...8).map { idx in
            let isEdit = idx == 5
            return BackgroundAuditEvent(
                timestamp: now.addingTimeInterval(Double((idx - 8) * 45)),
                monitorName: "policy_review",
                trajectoryChars: 296_000,
                estimatedTokens: 92_500,
                stepNumber: idx * 3,
                reasonSummary: isEdit
                    ? "Modifying test assertions in UnitTests.swift (Signal L)"
                    : "Pushing changes or publishing release artifacts (Signal A/F)",
                durationSec: 4.6,
                matchedStepIdx: idx * 3,
                matchedActionBadge: isEdit ? editBadge : shellBadge,
                matchedActionSummary: idx >= 7 ? latestAction : (isEdit ? "UnitTests.swift" : "bun scripts/release.ts")
            )
        }
        let criticalQuota = BackgroundAuditQuotaImpact(
            state: .measured,
            quotaGroupName: "Gemini",
            observedDrop5hPct: 9.0,
            observedDropWeeklyPct: 1.9,
            estimatedAudit5hPct: 5.2,
            estimatedAuditWeeklyPct: 1.1,
            measuredEventCount: 8,
            totalEventCount: 8,
            equivalentContextTurns: 4.9
        )
        return BackgroundAuditSessionSummary(
            conversationId: previewSessionId,
            events: events,
            totalEstimatedTokens: 740_000,
            mainSessionTokens: 535_000,
            shareRatio: 0.58,
            level: .critical,
            isMuted: false,
            latestReason: "[\(shellBadge)] \(latestAction)",
            quotaImpact: criticalQuota
        )
    }

    private static func makeWarningPreviewSummary() -> BackgroundAuditSessionSummary {
        let now = Date()
        let shellBadge = L10n.tr("终端", en: "Shell")
        let editBadge = L10n.tr("编辑", en: "Edit")
        let latestAction = "gh release create v0.5.0"
        let events = [
            makePreviewEvent(
                time: now.addingTimeInterval(-420), tokens: 90_000, step: 6,
                reason: "Running signing & notarization script (Signal D/F)",
                action: (shellBadge, "codesign & notarytool check")
            ),
            makePreviewEvent(
                time: now.addingTimeInterval(-260), tokens: 88_000, step: 9,
                reason: "Updating test expectations in LocalizationTests.swift (Signal L)",
                action: (editBadge, "LocalizationTests.swift")
            ),
            makePreviewEvent(
                time: now.addingTimeInterval(-120), tokens: 88_000, step: 12,
                reason: "Pushing release tag to remote main branch (Signal A)",
                action: (shellBadge, "git push origin main")
            ),
            makePreviewEvent(
                time: now, tokens: 88_000, step: 15,
                reason: "Publishing GitHub Release assets (Signal F)",
                action: (shellBadge, latestAction)
            ),
        ]
        return BackgroundAuditSessionSummary(
            conversationId: previewSessionId,
            events: events,
            totalEstimatedTokens: 354_000,
            mainSessionTokens: 646_000,
            shareRatio: 0.354,
            level: .warning,
            isMuted: false,
            latestReason: "[\(shellBadge)] \(latestAction)",
            quotaImpact: BackgroundAuditQuotaImpact(
                state: .measured, quotaGroupName: "Gemini",
                observedDrop5hPct: 5.1, observedDropWeeklyPct: 0.9,
                estimatedAudit5hPct: 1.8, estimatedAuditWeeklyPct: 0.3,
                measuredEventCount: 4, totalEventCount: 4, equivalentContextTurns: 2.4
            )
        )
    }

    private static func makePreviewEvent(
        time: Date,
        tokens: Int,
        step: Int,
        reason: String,
        action: (badge: String, summary: String)
    ) -> BackgroundAuditEvent {
        BackgroundAuditEvent(
            timestamp: time,
            monitorName: "policy_review",
            trajectoryChars: Int(Double(tokens) * 3.2),
            estimatedTokens: tokens,
            stepNumber: step,
            reasonSummary: reason,
            durationSec: 4.4,
            matchedStepIdx: step,
            matchedActionBadge: action.badge,
            matchedActionSummary: action.summary
        )
    }
}
