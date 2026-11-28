import AgyPulseCore
import Foundation

/// OverlayViewModel 的 Recap 空闲预生成执行与失败冷却/熔断控制扩展
extension OverlayViewModel {
    private static var recapFailureCooldownSec: TimeInterval { 600 }
    private static var idlePregenerationMinIntervalSec: TimeInterval { 15.0 }

    func performIdlePregeneration(for conversationId: String) async {
        guard recapPreferences.isEnabled,
              recapPreferences.pregenerateOnIdle,
              recapPreferences.engineMode != .localOnly,
              recapGenerationTask == nil,
              snapshot.conversationId == conversationId,
              snapshot.stats.liveActivity.state == .idle else {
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
                acquirePolicy: .dropIfBusy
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
        guard recapPreferences.engineMode == .antigravityCLI else { return true }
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
        return !isRecapAttemptCoolingDown(conversationId: conversationId, lastStepIdx: lastStepIdx)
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
        guard let expiresAt = failedRecapAttemptByKey[key] else { return false }
        if expiresAt > now {
            return true
        }
        failedRecapAttemptByKey.removeValue(forKey: key)
        return false
    }

    func recordFailedRecapAttempt(
        conversationId: String,
        lastStepIdx: Int,
        now: Date = Date()
    ) {
        let key = recapAttemptKey(conversationId: conversationId, lastStepIdx: lastStepIdx)
        failedRecapAttemptByKey[key] = now.addingTimeInterval(Self.recapFailureCooldownSec)
        if failedRecapAttemptByKey.count > 40 {
            failedRecapAttemptByKey = failedRecapAttemptByKey.filter { $0.value > now }
        }
        if failedRecapAttemptByKey.count > 40,
           let oldestKey = failedRecapAttemptByKey.min(by: { $0.value < $1.value })?.key {
            failedRecapAttemptByKey.removeValue(forKey: oldestKey)
        }
    }

    func clearRecapFailureBackoffs() {
        failedRecapAttemptByKey.removeAll()
        SessionRecapModelCooldownStore.shared.clearGlobalAgyBackoff()
    }
}
