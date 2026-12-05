import AgyPulseCore
import Foundation

/// Recap 调度与防抖节流内部运行态缓存
struct RecapRuntimeState {
    var failedAttemptByKey: [String: Date] = [:]
    var lastSuccessUptimeBySession: [String: TimeInterval] = [:]
    var lastObservedActivityStateBySession: [String: LiveActivityState] = [:]
}

/// OverlayViewModel 的 Recap 空闲预生成执行与失败冷却/熔断控制扩展
extension OverlayViewModel {
    private static var recapFailureCooldownSec: TimeInterval { 600 }
    private static var idlePregenerationMinIntervalSec: TimeInterval { 60.0 }
    private static var perSessionRecapCooldownSec: TimeInterval { 180.0 }

    func performIdlePregeneration(for conversationId: String) async {
        let isExplicitSelection = selectedConversationId != "auto" && !selectedConversationId.isEmpty
        guard recapPreferences.isEnabled,
              recapPreferences.pregenerateOnIdle,
              recapPreferences.engineMode != .localOnly,
              recapGenerationTask == nil,
              snapshot.conversationId == conversationId,
              snapshot.stats.liveActivity.state == .idle,
              snapshot.matchedByWindowTitle || isExplicitSelection else {
            return
        }
        guard canRunBackgroundAgyIdlePregeneration() else {
            return
        }

        let agyDir = telemetryService.sqliteReader.antigravityDir
        guard let context = SessionRecapContextExtractor.extract(
            snapshot: snapshot,
            contextCapMode: dropletPreferences.contextCapMode,
            antigravityDir: agyDir,
            nowEpochSec: Date().timeIntervalSince1970
        ) else {
            return
        }
        if recapCacheStore.lookup(conversationId: context.conversationId, lastStepIdx: context.lastStepIdx) != nil {
            return
        }
        guard shouldLaunchAsyncRecap(conversationId: context.conversationId, lastStepIdx: context.lastStepIdx) else {
            return
        }

        do {
            let result = try await SessionRecapGenerator.generateWithDetails(
                context: context,
                preferences: recapPreferences,
                apiKey: recapOpenAIAPIKey,
                availableAgyModels: recapModelCatalog.agyModels,
                quotas: snapshot.quotas,
                acquirePolicy: .dropIfBusy,
                availableCodexModels: recapModelCatalog.codexModels
            )
            guard !Task.isCancelled else { return }
            persistPregeneratedRecapResult(result, context: context)
        } catch {
            let isBusySkipped = (error as? SessionRecapError) == .agyBusySkipped
            if !(error is CancellationError) && !isBusySkipped {
                recordFailedRecapAttempt(
                    conversationId: context.conversationId,
                    lastStepIdx: context.lastStepIdx
                )
            }
        }
    }

    private func canRunBackgroundAgyIdlePregeneration() -> Bool {
        let isLocalCLI = recapPreferences.engineMode == .antigravityCLI || recapPreferences.engineMode == .codexCLI
        guard isLocalCLI else { return true }
        let gate = AgySubprocessConcurrencyGate.shared
        guard gate.activeCount == 0 else { return false }
        if let lastDone = gate.lastCompletedUptimeSec {
            let elapsed = ProcessInfo.processInfo.systemUptime - lastDone
            if elapsed < Self.idlePregenerationMinIntervalSec {
                return false
            }
        }
        return true
    }

    private func persistPregeneratedRecapResult(
        _ result: SessionRecapGenerationResult,
        context: SessionRecapContext
    ) {
        applyRuntimeAgyFallbackResult(result)
        recordSuccessfulRecap(conversationId: context.conversationId)
        recapCacheStore.save(
            SessionRecapCacheEntry(
                conversationId: context.conversationId,
                lastStepIdx: context.lastStepIdx,
                summary: result.summary,
                engineLabel: result.engineLabel,
                updatedAtEpochSec: Date().timeIntervalSince1970
            )
        )
        recapCachedCount = recapCacheStore.entryCount()
    }

    func shouldLaunchAsyncRecap(conversationId: String, lastStepIdx: Int) -> Bool {
        guard recapPreferences.engineMode != .localOnly else { return false }
        if recapPreferences.engineMode == .antigravityCLI,
           SessionRecapModelCooldownStore.shared.activeGlobalAgyBackoffRemainingSec() != nil {
            return false
        }
        if isSessionRecapSuccessCoolingDown(conversationId: conversationId) {
            return false
        }
        return !isRecapAttemptCoolingDown(conversationId: conversationId, lastStepIdx: lastStepIdx)
    }

    func recordSuccessfulRecap(
        conversationId: String,
        nowUptimeSec: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        guard !conversationId.isEmpty else { return }
        recapRuntimeState.lastSuccessUptimeBySession[conversationId] = nowUptimeSec
        if recapRuntimeState.lastSuccessUptimeBySession.count > 40 {
            let cutoff = nowUptimeSec - Self.perSessionRecapCooldownSec
            recapRuntimeState.lastSuccessUptimeBySession = recapRuntimeState.lastSuccessUptimeBySession.filter {
                $0.value > cutoff
            }
        }
        if recapRuntimeState.lastSuccessUptimeBySession.count > 40,
           let oldestKey = recapRuntimeState.lastSuccessUptimeBySession.min(by: { $0.value < $1.value })?.key {
            recapRuntimeState.lastSuccessUptimeBySession.removeValue(forKey: oldestKey)
        }
    }

    func isSessionRecapSuccessCoolingDown(
        conversationId: String,
        nowUptimeSec: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        guard !conversationId.isEmpty,
              let lastSuccessUptime = recapRuntimeState.lastSuccessUptimeBySession[conversationId] else {
            return false
        }
        let elapsed = nowUptimeSec - lastSuccessUptime
        if elapsed >= 0, elapsed < Self.perSessionRecapCooldownSec {
            return true
        }
        recapRuntimeState.lastSuccessUptimeBySession.removeValue(forKey: conversationId)
        return false
    }

    func recapAttemptKey(conversationId: String, lastStepIdx: Int) -> String {
        "\(conversationId)#\(lastStepIdx)"
    }

    func isRecapAttemptCoolingDown(
        conversationId: String,
        lastStepIdx: Int,
        now: Date = Date()
    ) -> Bool {
        let key = recapAttemptKey(conversationId: conversationId, lastStepIdx: lastStepIdx)
        guard let expiresAt = recapRuntimeState.failedAttemptByKey[key] else { return false }
        if expiresAt > now {
            return true
        }
        recapRuntimeState.failedAttemptByKey.removeValue(forKey: key)
        return false
    }

    func recordFailedRecapAttempt(
        conversationId: String,
        lastStepIdx: Int,
        now: Date = Date()
    ) {
        let key = recapAttemptKey(conversationId: conversationId, lastStepIdx: lastStepIdx)
        recapRuntimeState.failedAttemptByKey[key] = now.addingTimeInterval(Self.recapFailureCooldownSec)
        if recapRuntimeState.failedAttemptByKey.count > 40 {
            recapRuntimeState.failedAttemptByKey = recapRuntimeState.failedAttemptByKey.filter { $0.value > now }
        }
        if recapRuntimeState.failedAttemptByKey.count > 40,
           let oldestKey = recapRuntimeState.failedAttemptByKey.min(by: { $0.value < $1.value })?.key {
            recapRuntimeState.failedAttemptByKey.removeValue(forKey: oldestKey)
        }
    }

    func clearRecapFailureBackoffs() {
        recapRuntimeState.failedAttemptByKey.removeAll()
        recapRuntimeState.lastSuccessUptimeBySession.removeAll()
        SessionRecapModelCooldownStore.shared.clearGlobalAgyBackoff()
    }
}
