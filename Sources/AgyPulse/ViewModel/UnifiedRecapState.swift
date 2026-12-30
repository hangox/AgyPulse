import AgyPulseCore
import Foundation
import Observation

@MainActor @Observable
final class UnifiedRecapState {
    struct Entry: Identifiable {
        let id = UUID()
        let conversation: String
        let payload: DropletRecapPayload
    }

    private(set) var latestByConversation: [String: Entry] = [:]
    @ObservationIgnored private var conversationOrder: [String] = []
    private(set) var visible: Entry?
    static let autoDismissKey = "agypulse.unified.recap.autoDismiss"
    var autoDismiss: Bool { UserDefaults.standard.object(forKey: Self.autoDismissKey) as? Bool ?? true }
    private(set) var paused = false
    private(set) var remaining: TimeInterval?
    private(set) var duration: TimeInterval?
    @ObservationIgnored private var deadline: TimeInterval?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored var suppressedToken: Int?
    var manual = false

    func latest(for conversationId: String) -> Entry? {
        let key = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        return latestByConversation[key] ?? (key.isEmpty ? nil : latestByConversation[""])
    }

    func record(_ payload: DropletRecapPayload, conversation: String) -> Entry {
        let key = conversation.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = latestByConversation[key], existing.payload == payload {
            return existing
        }
        let entry = Entry(conversation: key, payload: payload)
        latestByConversation[key] = entry
        conversationOrder.removeAll { $0 == key }
        conversationOrder.insert(key, at: 0)
        if conversationOrder.count > 50, let evicted = conversationOrder.popLast() {
            latestByConversation.removeValue(forKey: evicted)
        }
        return entry
    }

    func present(_ entry: Entry, hold: Double?) {
        let hovering = paused
        dismiss()
        visible = entry
        duration = hold
        remaining = hold
        paused = hovering
        if !hovering { resume() }
    }

    func hover(_ inside: Bool) {
        guard visible != nil, duration != nil, paused != inside else { return }
        paused = inside
        if inside {
            timer?.cancel()
            if let deadline { remaining = max(0, deadline - ProcessInfo.processInfo.systemUptime) }
        } else {
            resume()
        }
    }

    private func resume() {
        guard let remaining else { return }
        deadline = ProcessInfo.processInfo.systemUptime + remaining
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        timer?.cancel()
        timer = nil
        visible = nil
        paused = false
        remaining = nil
        duration = nil
        deadline = nil
    }

    func clear() {
        dismiss()
        latestByConversation.removeAll()
        conversationOrder.removeAll()
    }
}

extension OverlayViewModel {
    func syncUnifiedActivity() {
        if snapshot.stats.liveActivity.state != .idle && unified.recap.visible != nil { dismissUnifiedRecap() }
    }

    /// 加载中不启动倒计时，生成完成后再按偏好计时
    func resolvedUnifiedRecapHoldDuration(for payload: DropletRecapPayload) -> Double? {
        guard !payload.isLoading, unified.recap.autoDismiss else { return nil }
        return 10
    }

    func receiveUnifiedRecap(_ payload: DropletRecapPayload, conversationId: String? = nil) {
        guard isUnified, recapPreferences.isEnabled else { return }
        let targetConversation = (conversationId ?? snapshot.conversationId)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !targetConversation.isEmpty && !snapshot.conversationId.isEmpty
            && targetConversation != snapshot.conversationId {
            return
        }
        let state = unified.recap
        let entry = state.record(payload, conversation: targetConversation)
        guard state.suppressedToken != sessionSwitchToken,
              snapshot.stats.liveActivity.state == .idle,
              !isManuallyHidden else {
            return
        }
        dismissAllStatusBarDrawers()
        state.present(entry, hold: resolvedUnifiedRecapHoldDuration(for: payload))
    }

    func replay(_ entry: UnifiedRecapState.Entry) {
        dismissAllStatusBarDrawers()
        unified.recap.present(entry, hold: resolvedUnifiedRecapHoldDuration(for: entry.payload))
    }

    func canReplayLastUnifiedRecap(for conversationId: String? = nil) -> Bool {
        guard recapPreferences.isEnabled else { return false }
        let rawId = conversationId ?? activeConversationId
        let targetId = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        if unified.recap.latest(for: targetId) != nil { return true }
        return isLiveActivityIdle && !targetId.isEmpty
    }

    func replayLastUnifiedRecap(for surface: UnifiedBarSurface) {
        let hostId = snapshot(forHostWindowID: surface.id).conversationId
        let targetId = hostId.isEmpty ? activeConversationId : hostId
        if let entry = unified.recap.latest(for: targetId) {
            replay(entry)
            return
        }
        guard recapPreferences.isEnabled, isLiveActivityIdle, !snapshot.conversationId.isEmpty else { return }
        dismissAllStatusBarDrawers()
        regenerateUnifiedRecap()
    }

    func dismissUnifiedRecap() {
        unified.recap.suppressedToken = sessionSwitchToken
        unified.recap.dismiss()
    }

    func dismissUnifiedPopup() {
        if shouldShowDropletDiskWritePopup {
            diskWriteAlertState.dismissedPopupLevel = effectiveDiskWriteSummary.level
        }
        if shouldShowDropletAuditPopup {
            let active = effectiveAuditSummary
            dismissedAuditPopupLevelBySession[active.conversationId] = active.level
        }
        dismissUnifiedRecap()
    }

    func unifiedPopup(for surface: UnifiedBarSurface) -> AlertOverlayHostRouter.Alert? {
        guard surface.host == .antigravity, surface.id == trackedWindow.hostWindowID,
              AlertOverlayHostRouter.host(unified: isUnified, compact: surface.compact) != .droplet else { return nil }
        let recapMatchesHost: Bool
        if let visible = unified.recap.visible {
            let hostConvId = snapshot(forHostWindowID: surface.id).conversationId
            recapMatchesHost = hostConvId.isEmpty || visible.conversation.isEmpty || visible.conversation == hostConvId
        } else {
            recapMatchesHost = false
        }
        return AlertOverlayHostRouter.highest(
            disk: shouldShowDropletDiskWritePopup, audit: shouldShowDropletAuditPopup,
            recap: recapMatchesHost
        )
    }

    func regenerateUnifiedRecap() {
        guard isUnified, recapPreferences.isEnabled, let key = lastObservedSessionKey,
              snapshot.stats.liveActivity.state == .idle, !snapshot.conversationId.isEmpty else { return }
        recapGenerationTask?.cancel()
        recapExtractionTask?.cancel()
        unified.recap.suppressedToken = nil
        unified.recap.manual = true
        scheduleAsyncRecapExtraction(
            snapshot: snapshot, sessionKey: key, token: sessionSwitchToken,
            blankCompactTitle: resolveCompactSwitchTitle(snapshot: snapshot)
        )
    }
}
