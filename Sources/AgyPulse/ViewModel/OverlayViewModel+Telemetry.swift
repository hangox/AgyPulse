import AgyPulseCore
import AppKit
import SwiftUI

/// OverlayViewModel 的 FSEvents 实时监听、切窗即时刷新、异步配额绑定与保底轮询扩展
extension OverlayViewModel {
    /// 系统菜单栏当前应展示的 SF Symbol 图标名
    public var menuBarIconName: String {
        let allWidgetsOff = !dropletPreferences.showDroplet
            && !dropletPreferences.showComposerStatusBar
            && !stateMachine.isExpanded
        if isManuallyHidden || allWidgetsOff {
            return "bolt.slash.circle"
        }
        switch snapshot.stats.liveActivity.state {
        case .idle:
            return "bolt.horizontal.circle.fill"
        case .thinking, .streaming:
            return "waveform.circle.fill"
        case .tool:
            return "hammer.circle.fill"
        case .compacting:
            return "arrow.triangle.2.circlepath.circle.fill"
        }
    }

    func notifyMenuBarIconIfNeeded() {
        let next = menuBarIconName
        guard next != lastNotifiedMenuBarIconName else { return }
        lastNotifiedMenuBarIconName = next
        onMenuBarIconNameChanged?(next)
    }

    func installBackgroundQuotaHandler() {
        telemetryService.setBackgroundQuotaRefreshedHandler { [weak self] refreshedQuotas in
            guard !refreshedQuotas.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let (latestQuotas, rev) = await self.telemetryService.quotaClient.cachedQuotaSnapshotWithRevision()
                let effective = latestQuotas.isEmpty ? refreshedQuotas : latestQuotas
                guard rev >= self.lastAppliedQuotaRevision else { return }
                self.lastAppliedQuotaRevision = rev
                var didChange = false
                if self.snapshot.quotas != effective || self.snapshot.loadingState.isQuotaLoading {
                    self.snapshot.quotas = effective
                    self.snapshot.loadingState.isQuotaLoading = false
                    didChange = true
                }
                for hostID in self.snapshotsByHostWindowID.keys {
                    if self.snapshotsByHostWindowID[hostID]?.quotas != effective
                        || self.snapshotsByHostWindowID[hostID]?.loadingState.isQuotaLoading == true {
                        self.snapshotsByHostWindowID[hostID]?.quotas = effective
                        self.snapshotsByHostWindowID[hostID]?.loadingState.isQuotaLoading = false
                        didChange = true
                    }
                }
                guard didChange else { return }
                self.lastStatusBarDisplayRefreshUptime = ProcessInfo.processInfo.systemUptime
                self.refreshComposerStatusBarDisplayModel()
                self.recordAuditQuotaObservation(effective)
                self.evaluateClaudeWeeklyCycleIfNeeded(quotas: effective)
            }
        }
    }

    func installBackgroundCacheTTLHandler() {
        telemetryService.setBackgroundCacheTTLRefreshedHandler { [weak self] nextProfile in
            Task { @MainActor [weak self] in
                guard let self, self.snapshot.cacheTTLProfile != nextProfile else { return }
                self.snapshot.cacheTTLProfile = nextProfile
                self.lastStatusBarDisplayRefreshUptime = ProcessInfo.processInfo.systemUptime
                self.refreshComposerStatusBarDisplayModel()
            }
        }
    }

    func startStateFileWatcher() {
        guard stateFileWatcher == nil else { return }
        let dir = telemetryService.sqliteReader.antigravityDir
        let watcher = AntigravityStateFileWatcher(antigravityDir: dir) { [weak self] kinds in
            Task { @MainActor [weak self] in
                self?.handleStateFilesChanged(kinds)
            }
        }
        watcher.start()
        stateFileWatcher = watcher
    }

    func handleStateFilesChanged(_ kinds: AntigravityFileChangeKind) {
        let isBlankSession = trackedWindow.hostRouteSignal == .blankNewConversation || snapshot.conversationId.isEmpty
        if kinds.contains(.summary) || kinds.contains(.annotation) || snapshot.conversationId.isEmpty {
            pendingForceRecentListRefresh = true
        }
        guard shouldRunTelemetry else { return }
        if kinds.contains(.annotation) || ((kinds.contains(.conversationDB) || kinds.contains(.summary)) && isBlankSession) {
            let prevRoute = trackedWindow.hostRouteSignal
            let prevTitle = trackedWindow.windowTitle
            let useFast = kinds.contains(.annotation) || windowTracker.hasRecentHostInteraction()
            let cooldownNs = useFast
                ? AntigravityWindowTracker.forcedRouteRefreshCooldownNs
                : AntigravityWindowTracker.backgroundDBRouteRefreshCooldownNs
            windowTracker.requestImmediateRouteRefreshIfNeeded(cooldownNs: cooldownNs)
            // 同步触发路由/标题变更后已由 handleTrackedWindowUpdate 调度强制刷新，避免重复 SQLite 拉取
            if trackedWindow.hostRouteSignal != prevRoute || trackedWindow.windowTitle != prevTitle { return }
        }
        scheduleFileRefresh(immediate: kinds.contains(.annotation) || kinds.contains(.preselectedModel))
    }

    func handleTrackedWindowUpdate(_ nextTracked: TrackedWindowState) {
        let wasRunningTelemetry = shouldRunTelemetry
        let wasActive = trackedWindow.isAntigravityActive
        let prevTitle = trackedWindow.windowTitle
        let prevRoute = trackedWindow.hostRouteSignal
        let prevWindowID = trackedWindow.hostWindowID
        let prevHostFrame = trackedWindow.hostFrameCocoa

        trackedWindow = nextTracked
        if let activeID = activeInteractiveHostWindowID,
           !nextTracked.visibleHostWindows.contains(where: { $0.windowID == activeID }) {
            activeInteractiveHostWindowID = nextTracked.hostWindowID
        }
        handleHostWindowGeometryChangeForTaskHint(prevWindowID: prevWindowID, prevHostFrame: prevHostFrame)
        syncCompanionPools(with: nextTracked)
        syncTelemetryRunningState()

        let switchedToFront = !wasActive && nextTracked.isAntigravityActive
        if switchedToFront {
            handleAntigravityFrontSwitchForStarThanks()
        }

        if shouldRunTelemetry {
            let titleChanged = prevTitle != nextTracked.windowTitle
            let routeChanged = prevRoute != nextTracked.hostRouteSignal
            if !wasRunningTelemetry || switchedToFront || titleChanged || routeChanged || prevWindowID != nextTracked.hostWindowID {
                let forceQuota = !wasRunningTelemetry || switchedToFront
                Task { await self.refreshTelemetry(force: true, forceRefreshQuota: forceQuota) }
            }
            refreshUnfocusedHostSnapshotsIfNeeded(for: nextTracked)
            refreshHostThemeIfNeeded()
        }
    }

    func startPollingLoop() {
        guard pollingTask == nil else { return }
        pollingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled && self.shouldRunTelemetry {
                await self.refreshTelemetry(force: false)
                let isWorking = self.snapshot.stats.liveActivity.state != .idle || self.taskHintFeed.hasPendingOrActiveFeed
                let intervalNs = OverlayRestPolicy.telemetryInterval(
                    working: isWorking, foreground: self.trackedWindow.isAntigravityActive,
                    active: Self.activePollIntervalNs, idle: Self.pollIntervalNs
                )
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    func stopPollingLoop() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    func refreshTelemetry(force: Bool, forceRefreshQuota: Bool = false) async {
        if !force && (!shouldRunTelemetry || ProcessInfo.processInfo.systemUptime - lastFetchStart < 0.5) { return }
        if force {
            pendingForceRefresh = true
        }
        if forceRefreshQuota {
            pendingForceQuotaRefresh = true
        }
        if let existingTask = activeRefreshTask {
            await existingTask.value
            if !(force && pendingForceRefresh) {
                return
            }
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.activeRefreshTask = nil }
            repeat {
                self.pendingForceRefresh = false
                await self.performSingleTelemetryFetch()
            } while self.pendingForceRefresh && !Task.isCancelled
        }
        activeRefreshTask = task
        await task.value
    }

    func performSingleTelemetryFetch() async {
        cancelFileRefresh()
        lastFetchStart = ProcessInfo.processInfo.systemUptime
        let reqConv = selectedConversationId
        let reqLimit = stepLimit
        let host = trackedWindow
        let forceRecent = pendingForceRecentListRefresh
        let forceQuota = pendingForceQuotaRefresh
        pendingForceRecentListRefresh = false
        pendingForceQuotaRefresh = false

        if forceQuota {
            Task { [telemetryService] in await telemetryService.triggerBackgroundQuotaRefresh(force: true) }
        }
        var fetched = await telemetryService.fetchSnapshot(
            conversationId: reqConv, windowTitle: host.windowTitle, routeSignal: host.hostRouteSignal,
            stepLimit: reqLimit, waitForRemoteQuota: false, forceRefreshRecentList: forceRecent, forceRefreshQuota: false
        )
        // 若请求期间用户切换了目标会话，丢弃过期的旧会话响应
        let (latestQuotas, latestRev) = await telemetryService.quotaClient.cachedQuotaSnapshotWithRevision()
        guard reqConv == selectedConversationId, host.hostWindowID == trackedWindow.hostWindowID,
              host.hostRouteSignal == trackedWindow.hostRouteSignal, !Task.isCancelled else { return }
        if latestRev >= lastAppliedQuotaRevision, !latestQuotas.isEmpty {
            fetched.quotas = latestQuotas
            lastAppliedQuotaRevision = latestRev
        } else if latestRev < lastAppliedQuotaRevision {
            fetched.quotas = snapshot.quotas
        }
        applyFetchedTelemetrySnapshot(fetched, requestedLimit: reqLimit)
    }

    func applyFetchedTelemetrySnapshot(_ fetched: TelemetrySnapshot, requestedLimit: Int) {
        let displayChanged = !snapshot.hasSameDisplayContent(as: fetched)
        if let primaryID = trackedWindow.hostWindowID,
           displayChanged || snapshotsByHostWindowID[primaryID] == nil {
            snapshotsByHostWindowID[primaryID] = fetched
        }
        if displayChanged {
            snapshot = fetched
            notifyMenuBarIconIfNeeded()
        }
        if trackedWindow.hostFrameCocoa != nil, !fetched.conversationId.isEmpty {
            starPromptManager.recordHostSessionActivity(conversationId: fetched.conversationId)
        }
        statusBarConfigCoordinator?.pollConfigExistenceIfNeeded()
        let nowUptime = ProcessInfo.processInfo.systemUptime
        if displayChanged
            || lastStatusBarDisplayRefreshUptime == 0
            || (nowUptime - lastStatusBarDisplayRefreshUptime) >= 20.0 {
            lastStatusBarDisplayRefreshUptime = nowUptime
            refreshComposerStatusBarDisplayModel()
        }
        taskHintFeed.ingest(stats: fetched.stats)

        let nextSessionKey = fetched.conversationId.isEmpty ? "__blank__" : fetched.conversationId
        if TimelinePaginationPlanner.shouldResetStepLimit(
            previousSessionKey: lastObservedSessionKey,
            nextSessionKey: nextSessionKey
        ) {
            stepLimit = ConversationSQLiteReader.defaultStepLimit
            lastLoadMoreFailureUptime = nil
            if requestedLimit > ConversationSQLiteReader.defaultStepLimit,
               fetched.stats.steps.count > ConversationSQLiteReader.defaultStepLimit {
                pendingForceRefresh = true
            }
            sessionSwitchToken += 1
            handleSessionSwitchedForRecap(
                snapshot: fetched,
                sessionKey: nextSessionKey,
                token: sessionSwitchToken
            )
        }
        lastObservedSessionKey = nextSessionKey
        observeActivityForRecapPregeneration(snapshot: fetched)
        recordAuditQuotaObservation(fetched.quotas)
        evaluateClaudeWeeklyCycleIfNeeded(quotas: fetched.quotas)
        pollBackgroundAuditLogIfNeeded()
        pollDiskWriteMonitorIfNeeded()

        // 将微条显隐动画与当前帧水滴快照/切换令牌解耦至下一主队列周期，避免同帧隐式事务串扰
        DispatchQueue.main.async { [weak self] in
            self?.syncTaskHintDisplay()
        }
        refreshHostThemeIfNeeded()
    }

    /// 结合时间轴新增动作队列、实时运行活动与开关状态更新头顶微条，并按需调度下一条推进唤醒
    func syncTaskHintDisplay() {
        let resolution = taskHintFeed.resolve(
            activity: snapshot.stats.liveActivity,
            nowSec: ProcessInfo.processInfo.systemUptime,
            isEnabled: dropletPreferences.showDroplet && dropletPreferences.showTaskHintPill,
            isExpanded: stateMachine.isExpanded,
            isDragging: stateMachine.isDragging
        )

        let previousHint = displayedTaskHint
        let nextHint = resolution.hint
        if previousHint != nextHint {
            if previousHint?.isTimelineCard == true || nextHint?.isTimelineCard == true
                || (previousHint?.recapPayload != nil && nextHint?.recapPayload != nil)
                || previousHint?.semanticKey == nextHint?.semanticKey {
                // 数值原位刷新，步骤推入和显隐由卡片图层各自独立提交一次。
                displayedTaskHint = nextHint
            } else if previousHint == nil || nextHint == nil {
                withAnimation(.easeInOut(duration: 0.22)) {
                    displayedTaskHint = nextHint
                }
            } else {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
                    displayedTaskHint = nextHint
                }
            }
        }

        taskHintWakeTask?.cancel()
        taskHintWakeTask = nil
        guard let delaySec = resolution.nextWakeDelaySec else { return }
        let delayNs = UInt64(max(0.05, delaySec) * 1_000_000_000)
        taskHintWakeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self else { return }
            self.taskHintWakeTask = nil
            self.syncTaskHintDisplay()
        }
    }
}

public extension OverlayViewModel {
    /// 触底或预加载下一页历史步骤（含冷却保护、2000 步硬上限与无永久锁死回退）
    func loadMoreStepsIfNeeded(userInitiated: Bool = false) {
        let nowUptime = ProcessInfo.processInfo.systemUptime
        guard TimelinePaginationPlanner.canTriggerLoadMore(
            userInitiated: userInitiated, nowUptimeSec: nowUptime, lastFailureUptimeSec: lastLoadMoreFailureUptime
        ) else { return }

        let stats = snapshot.stats
        guard let nextLimit = TimelinePaginationPlanner.nextStepLimit(
            currentLimit: stepLimit, loadedCount: stats.steps.count, hasMoreSteps: stats.hasMoreSteps,
            isLoadingMore: isLoadingMoreSteps, maxStepLimit: ConversationSQLiteReader.maxStepLimit,
            pageIncrement: Self.pageStepIncrement
        ) else { return }

        isLoadingMoreSteps = true
        let prevLoadedCount = stats.steps.count
        let prevLimit = stepLimit
        let targetConversationId = snapshot.conversationId
        stepLimit = nextLimit

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingMoreSteps = false }
            await self.refreshTelemetry(force: true)
            guard self.snapshot.conversationId == targetConversationId else { return }
            let updatedStats = self.snapshot.stats
            if updatedStats.steps.count > prevLoadedCount {
                self.lastLoadMoreFailureUptime = nil
            } else if updatedStats.hasMoreSteps {
                self.stepLimit = prevLimit
                self.lastLoadMoreFailureUptime = ProcessInfo.processInfo.systemUptime
            }
        }
    }

    /// 将高频跳变的 liveActivity.elapsedSec 与各卡片切片隔离，仅在实质内容变更时刷新对应可观测属性
    func syncDerivedHudSlices(forceTimelineRebuild: Bool = false) {
        let stats = snapshot.stats
        let needsTimelineRebuild = forceTimelineRebuild || (lastTimelineSyncStats.map { prev in
            prev.steps != stats.steps
                || prev.userInputs != stats.userInputs
                || prev.compactSteps != stats.compactSteps
                || prev.modelsUsed != stats.modelsUsed
                || prev.orchestrator != stats.orchestrator
                || prev.hasMoreSteps != stats.hasMoreSteps
                || prev.cappedByMaxLimit != stats.cappedByMaxLimit
                || prev.totalSteps != stats.totalSteps
        } ?? true)

        if needsTimelineRebuild {
            lastTimelineSyncStats = stats
            let nextTimeline = TimelineRenderState.build(from: stats)
            if timelineRenderState != nextTimeline {
                timelineRenderState = nextTimeline
            }
        }

        let ring = MiniDotRingEvaluator.evaluate(stats: stats, preferences: dropletPreferences)
        if ringDisplay != ring { ringDisplay = ring }

        let cap = MiniDotRingEvaluator.contextCapTokens(
            for: stats.activeModel,
            mode: dropletPreferences.contextCapMode
        )
        let rawRatio: Double = (stats.totalSteps > 0 && cap > 0)
            ? Double(stats.summary.latestContextTokens) / Double(cap)
            : 0.0
        let contextRatio = min(max(rawRatio, 0.0), 1.0)
        let contextSeverity: ContextRingSeverity = contextRatio >= 0.85
            ? .critical
            : (contextRatio >= 0.70 ? .elevated : .normal)

        let nextHero = HUDHeroRenderSlice.build(from: stats, contextRatio: contextRatio, contextSeverity: contextSeverity)
        if hudHeroSlice != nextHero { hudHeroSlice = nextHero }

        let nextTrend = HUDTrendRenderSlice.build(from: stats)
        if hudTrendSlice != nextTrend { hudTrendSlice = nextTrend }

        if hudQuotas != snapshot.quotas { hudQuotas = snapshot.quotas }
    }
}
