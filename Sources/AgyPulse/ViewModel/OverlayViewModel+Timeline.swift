import AgyPulseCore
import Foundation
import Observation

/// 同时只展示一份时间轴。持有旧快照使数组存储在判等期间有效，原地修改会触发写时复制。
private extension ConversationStatsSnapshot {
    var needsFullTimelineFetch: Bool {
        guard appliedLimit < ConversationSQLiteReader.maxStepLimit else { return false }
        // 没有模型步骤时，读库层也会对独立的输入和压缩条目截尾。
        return hasMoreSteps || totalSteps > steps.count
            || (steps.isEmpty && max(userInputs.count, compactSteps.count) >= max(1, appliedLimit))
    }

    func sharesTimelineStorage(with other: Self) -> Bool {
        func sameBuffer<T>(_ lhs: [T], _ rhs: [T]) -> Bool {
            guard lhs.count == rhs.count else { return false }
            return lhs.withUnsafeBufferPointer { left in
                rhs.withUnsafeBufferPointer { right in left.baseAddress == right.baseAddress }
            }
        }
        return conversationId == other.conversationId && totalSteps == other.totalSteps
            && hasMoreSteps == other.hasMoreSteps && cappedByMaxLimit == other.cappedByMaxLimit
            && (orchestrator != nil) == (other.orchestrator != nil)
            && sameBuffer(steps, other.steps) && sameBuffer(userInputs, other.userInputs)
            && sameBuffer(compactSteps, other.compactSteps) && sameBuffer(modelsUsed, other.modelsUsed)
    }
}

/// 新缓冲区可能只有活动计时变化。串行核对完整内容，避免漏掉中间步骤的动作、模型或速率修正。
private actor TimelineWorker {
    func build(_ stats: ConversationStatsSnapshot, previous: ConversationStatsSnapshot?) -> TimelineRenderState? {
        guard !Task.isCancelled else { return nil }
        if let previous, previous.conversationId == stats.conversationId,
           previous.totalSteps == stats.totalSteps, previous.hasMoreSteps == stats.hasMoreSteps,
           previous.cappedByMaxLimit == stats.cappedByMaxLimit,
           previous.modelsUsed == stats.modelsUsed, (previous.orchestrator != nil) == (stats.orchestrator != nil),
           previous.steps == stats.steps, previous.compactSteps == stats.compactSteps, previous.userInputs == stats.userInputs {
            return nil
        }
        return Task.isCancelled ? nil : TimelineRenderState.build(from: stats)
    }
}

@MainActor @Observable
final class TimelineDisplayCache {
    struct Fetch {
        let title: String?
        let limit: Int
        let task: Task<Void, Never>
    }

    var loading = false
    var trend = HUDTrendRenderSlice.empty
    @ObservationIgnored var dirty = true
    @ObservationIgnored var previous: ConversationStatsSnapshot?
    @ObservationIgnored var pending: ConversationStatsSnapshot?
    @ObservationIgnored var buildTask: Task<Void, Never>?
    @ObservationIgnored var secondary: [Int: Fetch] = [:]
    @ObservationIgnored fileprivate let worker = TimelineWorker()

    func cancelBuild() {
        buildTask?.cancel()
        buildTask = nil
        pending = nil
        dirty = true
    }

    func prune(except ids: Set<Int>) {
        for id in secondary.keys where !ids.contains(id) {
            secondary.removeValue(forKey: id)?.task.cancel()
        }
    }

    func cancelAll() {
        cancelBuild()
        prune(except: [])
    }
}

extension OverlayViewModel {
    public var shouldShowPanel: Bool { shouldRunTelemetry }
    public var expandDirection: HUDExpandDirection { anchorPosition.preferredExpandDirection }

    var timelineNeedsRebuild: Bool { timelineCache.dirty }

    private var timelineSurface: UnifiedBarSurface? {
        guard isUnified else { return nil }
        let surface = unified.pinnedSurface ?? expandedDrawerHostWindowID.flatMap { composerStatusBarControllers[$0]?.surface }
        guard let surface, surface.host == .antigravity, surface.tab == .steps,
              surface.expanded || unified.pinnedSurface === surface else { return nil }
        return surface
    }

    var isTimelineDisplayVisible: Bool {
        if isUnified { return timelineSurface != nil }
        return stateMachine.isExpanded || panelControllers.values.contains { $0.stateMachine.isExpanded }
    }

    private var timelineHostID: Int? {
        timelineSurface?.id ?? activeInteractiveHostWindowID ?? trackedWindow.hostWindowID
    }

    func effectiveStepLimit(for hostID: Int?) -> Int {
        // 汇总和趋势独立于步骤分页。常驻条、微条、缓存与概览只需要尾部窗口。
        isTimelineDisplayVisible && timelineHostID == hostID
            ? ConversationSQLiteReader.maxStepLimit : ConversationSQLiteReader.defaultStepLimit
    }

    func timelineVisibilityChanged() {
        syncTimelineIfNeeded()
        guard isTimelineDisplayVisible, shouldRunTelemetry else { return }
        if let id = timelineHostID, id != trackedWindow.hostWindowID {
            if snapshotsByHostWindowID[id]?.stats.needsFullTimelineFetch != false,
               let host = trackedWindow.visibleHostWindows.first(where: { $0.windowID == id }) {
                refreshSecondarySnapshot(host)
            }
        } else if snapshot.stats.needsFullTimelineFetch {
            Task { [weak self] in
                guard let self, self.isTimelineDisplayVisible, self.shouldRunTelemetry,
                      self.timelineHostID == self.trackedWindow.hostWindowID, self.snapshot.stats.needsFullTimelineFetch else { return }
                await self.refreshTelemetry(force: true)
            }
        }
    }

    func syncTimelineIfNeeded(force: Bool = false) {
        let cache = timelineCache
        if force { cache.previous = nil }
        guard isTimelineDisplayVisible || force else {
            cache.cancelBuild()
            return
        }
        let stats: ConversationStatsSnapshot?
        if let id = timelineHostID, id != trackedWindow.hostWindowID {
            stats = snapshotsByHostWindowID[id]?.stats
        } else {
            stats = snapshot.stats
        }
        // 首次完整快照返回前不创建局部滚动条，超过上限的会话依旧采用固定的最近 2000 步。
        guard let stats, !stats.needsFullTimelineFetch else {
            cache.cancelBuild()
            if !cache.loading { cache.loading = true }
            return
        }
        scheduleTimelineBuild(stats, force: force)
    }

    private func scheduleTimelineBuild(_ stats: ConversationStatsSnapshot, force: Bool) {
        let cache = timelineCache
        let trend = HUDTrendRenderSlice.build(from: stats)
        if cache.trend != trend { cache.trend = trend }
        if !force, cache.pending?.sharesTimelineStorage(with: stats) == true { return }
        let opening = cache.dirty && cache.pending == nil
        cache.cancelBuild()
        let previous = cache.previous
        if previous?.sharesTimelineStorage(with: stats) == true {
            cache.dirty = false
            if cache.loading { cache.loading = false }
            return
        }
        if (opening || previous?.conversationId != stats.conversationId) && !cache.loading { cache.loading = true }
        cache.pending = stats
        let worker = cache.worker
        cache.buildTask = Task { [weak self] in
            let next = await worker.build(stats, previous: previous)
            guard !Task.isCancelled, let self else { return }
            if let next { self.timelineRenderState = next }
            self.timelineCache.previous = stats
            self.timelineCache.pending = nil
            self.timelineCache.buildTask = nil
            self.timelineCache.dirty = false
            if self.timelineCache.loading { self.timelineCache.loading = false }
        }
    }

    /// 同一副窗只保留最新标题和目标步数对应的请求，切换主窗后拒收旧响应。
    func refreshSecondarySnapshot(_ host: TrackedHostWindow) {
        let id = host.windowID
        let title = host.title
        let limit = effectiveStepLimit(for: id)
        if let current = timelineCache.secondary[id] {
            if current.title == title && current.limit == limit { return }
            current.task.cancel()
        }
        let task = Task { [weak self, telemetryService] in
            guard !Task.isCancelled else { return }
            let fetched = await telemetryService.fetchSnapshot(conversationId: "auto", windowTitle: title, stepLimit: limit)
            guard !Task.isCancelled, let self else { return }
            self.timelineCache.secondary[id] = nil
            guard self.shouldRunTelemetry, self.trackedWindow.hostWindowID != id,
                  self.effectiveStepLimit(for: id) == limit,
                  self.trackedWindow.visibleHostWindows.contains(where: { $0.windowID == id && $0.title == title }) else { return }
            if self.snapshotsByHostWindowID[id]?.hasSameDisplayContent(as: fetched) != true {
                self.snapshotsByHostWindowID[id] = fetched
                self.refreshComposerStatusBarDisplayModel(forHostWindowID: id)
            }
            if self.timelineHostID == id { self.syncTimelineIfNeeded() }
        }
        timelineCache.secondary[id] = .init(title: title, limit: limit, task: task)
    }
}
