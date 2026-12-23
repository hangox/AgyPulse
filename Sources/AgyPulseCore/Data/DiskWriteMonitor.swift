import Foundation

/// Antigravity 进程组磁盘写入、版本状态与大体积任务日志探测协议（方便单测注入替身）
public protocol AntigravityProcessDiskProbing: Sendable {
    func sampleProcesses() -> [DiskWriteProcessSample]
    func detectHostVersion(samplePaths: [String]) -> DiskWriteHostVersionInfo
    func findSuspectLargeTaskLog(antigravityDir: URL, conversationId: String, now: Date) -> DiskWriteLargeTaskLogInfo?
}

/// 进程组磁盘异常写入监控器（锁外探针 I/O、增量速率计算、连续超标防抖、恢复滞后与 30 分钟静音冷却）
public final class DiskWriteMonitor: @unchecked Sendable {
    private struct PreviousSample {
        let diskWrittenBytes: UInt64
        let logicalWrittenBytes: UInt64
    }

    private struct RateSnapshot {
        let totalDiskRateBps: Double
        let totalLogicalRateBps: Double
        let totalDiskWrittenBytes: UInt64
        let totalLogicalWrittenBytes: UInt64
        let topProcesses: [DiskWriteProcessSample]
    }

    private struct BreachEvaluationSnapshot {
        let level: DiskWriteAlertLevel
        let peakRateBps: Double
        let sustainedSec: TimeInterval
        let isSnoozed: Bool
        let needsLogScan: Bool
    }

    private struct SnoozeState {
        let level: DiskWriteAlertLevel
        let until: Date
    }

    private let probe: any AntigravityProcessDiskProbing
    private let minPollIntervalSec: TimeInterval
    private let nowProvider: @Sendable () -> Date
    private let lock = NSLock()

    private var lastPollDate: Date?
    private var previousByPID: [Int32: PreviousSample] = [:]
    private var consecutiveBreachCount: Int = 0
    private var breachStartDate: Date?
    private var recoveryStartDate: Date?
    private var peakRateBps: Double = 0
    private var activeLevel: DiskWriteAlertLevel = .none
    private var snoozeState: SnoozeState?
    private var cachedSummary: DiskWriteAlertSummary = .empty

    public init(
        probe: any AntigravityProcessDiskProbing = SystemAntigravityProcessDiskProbe(),
        minPollIntervalSec: TimeInterval = 3.0,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.probe = probe
        self.minPollIntervalSec = max(0, minPollIntervalSec)
        self.nowProvider = nowProvider
    }

    /// 按节流间隔采样进程写入增量并更新告警状态（全部系统调用与磁盘 stat 均在锁外执行）
    public func pollIfNeeded(
        config: DiskWriteAlertConfig,
        antigravityDir: URL,
        conversationId: String
    ) -> DiskWriteAlertSummary {
        guard config.isEnabled else {
            resetState()
            return .empty
        }

        let now = nowProvider()
        lock.lock()
        if let lastPollDate, now.timeIntervalSince(lastPollDate) < minPollIntervalSec {
            let existing = cachedSummary
            lock.unlock()
            return existing
        }
        let prevPollDate = lastPollDate
        lock.unlock()

        // 在锁外执行 syscall 与 plist 读取，防止阻塞并发 reset/snooze
        let rawSamples = probe.sampleProcesses()
        let hostVersion = probe.detectHostVersion(samplePaths: rawSamples.map(\.executablePath))
        let elapsedSec = prevPollDate.map { now.timeIntervalSince($0) }

        lock.lock()
        lastPollDate = now
        let rateSnapshot = computeRateSnapshotLocked(rawSamples: rawSamples, elapsedSec: elapsedSec)
        guard let elapsedSec, elapsedSec > 0.1 else {
            let baseline = makeBaselineSummary(rateSnapshot: rateSnapshot, hostVersion: hostVersion)
            cachedSummary = baseline
            lock.unlock()
            return baseline
        }

        let eval = evaluateAndCaptureStateLocked(
            rateBps: rateSnapshot.totalDiskRateBps, now: now, config: config, isAffectedVersion: hostVersion.isAffectedVersion
        )
        lock.unlock()

        let suspectLog = eval.needsLogScan
            ? probe.findSuspectLargeTaskLog(antigravityDir: antigravityDir, conversationId: conversationId, now: now)
            : nil
        let nextSummary = DiskWriteAlertSummary(
            level: eval.level, currentRateBps: rateSnapshot.totalDiskRateBps,
            logicalRateBps: rateSnapshot.totalLogicalRateBps, peakRateBps: eval.peakRateBps,
            totalDiskWrittenBytes: rateSnapshot.totalDiskWrittenBytes,
            totalLogicalWrittenBytes: rateSnapshot.totalLogicalWrittenBytes,
            sustainedSec: eval.sustainedSec, topProcesses: rateSnapshot.topProcesses,
            hostVersion: hostVersion, suspectLog: suspectLog, isSnoozed: eval.isSnoozed
        )
        lock.lock()
        cachedSummary = nextSummary
        lock.unlock()
        return nextSummary
    }

    private func evaluateAndCaptureStateLocked(
        rateBps: Double, now: Date, config: DiskWriteAlertConfig, isAffectedVersion: Bool
    ) -> BreachEvaluationSnapshot {
        evaluateBreachAndRecoveryLocked(
            rateBps: rateBps, now: now, config: config, isAffectedVersion: isAffectedVersion
        )
        let needsLogScan = consecutiveBreachCount > 0 || activeLevel >= .warning
        let isSnoozed = resolveSnoozedStateLocked(for: activeLevel, now: now)
        let sustainedSec = needsLogScan ? (breachStartDate.map { max(0, now.timeIntervalSince($0)) } ?? 0) : 0
        return BreachEvaluationSnapshot(
            level: activeLevel, peakRateBps: peakRateBps, sustainedSec: sustainedSec,
            isSnoozed: isSnoozed, needsLogScan: needsLogScan
        )
    }

    /// 用户点击「忽略 30 分钟」后压制当前同级或更低级别弹窗，若后续升级到更高级别可自动破冰
    @discardableResult
    public func snoozeCurrentAlert(durationSec: TimeInterval = DiskWriteAlertConfig.snoozeDurationSec) -> DiskWriteAlertSummary {
        let now = nowProvider()
        lock.lock()
        defer { lock.unlock() }
        guard activeLevel >= .warning else { return cachedSummary }
        snoozeState = SnoozeState(level: activeLevel, until: now.addingTimeInterval(durationSec))
        cachedSummary = DiskWriteAlertSummary(
            level: cachedSummary.level, currentRateBps: cachedSummary.currentRateBps,
            logicalRateBps: cachedSummary.logicalRateBps, peakRateBps: cachedSummary.peakRateBps,
            totalDiskWrittenBytes: cachedSummary.totalDiskWrittenBytes,
            totalLogicalWrittenBytes: cachedSummary.totalLogicalWrittenBytes,
            sustainedSec: cachedSummary.sustainedSec, topProcesses: cachedSummary.topProcesses,
            hostVersion: cachedSummary.hostVersion, suspectLog: cachedSummary.suspectLog,
            isSnoozed: true, isPreview: cachedSummary.isPreview
        )
        return cachedSummary
    }

    public func resetState() {
        lock.lock()
        defer { lock.unlock() }
        lastPollDate = nil
        previousByPID.removeAll()
        consecutiveBreachCount = 0
        breachStartDate = nil
        recoveryStartDate = nil
        peakRateBps = 0
        activeLevel = .none
        snoozeState = nil
        cachedSummary = .empty
    }

    private func makeBaselineSummary(
        rateSnapshot: RateSnapshot,
        hostVersion: DiskWriteHostVersionInfo
    ) -> DiskWriteAlertSummary {
        DiskWriteAlertSummary(
            level: .none, currentRateBps: 0, logicalRateBps: 0, peakRateBps: 0,
            totalDiskWrittenBytes: rateSnapshot.totalDiskWrittenBytes,
            totalLogicalWrittenBytes: rateSnapshot.totalLogicalWrittenBytes,
            sustainedSec: 0, topProcesses: rateSnapshot.topProcesses,
            hostVersion: hostVersion, suspectLog: nil, isSnoozed: false
        )
    }

    private func computeRateSnapshotLocked(
        rawSamples: [DiskWriteProcessSample],
        elapsedSec: TimeInterval?
    ) -> RateSnapshot {
        var nextByPID: [Int32: PreviousSample] = [:]
        nextByPID.reserveCapacity(rawSamples.count)
        var totalDiskBytes: UInt64 = 0
        var totalLogicalBytes: UInt64 = 0
        var totalDiskRate: Double = 0
        var totalLogicalRate: Double = 0

        var computedSamples = rawSamples.map { sample -> DiskWriteProcessSample in
            totalDiskBytes &+= sample.diskWrittenBytes; totalLogicalBytes &+= sample.logicalWrittenBytes
            nextByPID[sample.pid] = PreviousSample(
                diskWrittenBytes: sample.diskWrittenBytes, logicalWrittenBytes: sample.logicalWrittenBytes
            )
            let rates = resolveSampleRatesLocked(for: sample, elapsedSec: elapsedSec)
            totalDiskRate += rates.diskRate; totalLogicalRate += rates.logicalRate
            return DiskWriteProcessSample(
                pid: sample.pid, roleName: sample.roleName, executablePath: sample.executablePath,
                diskWrittenBytes: sample.diskWrittenBytes, logicalWrittenBytes: sample.logicalWrittenBytes,
                diskWriteRateBps: rates.diskRate, logicalWriteRateBps: rates.logicalRate
            )
        }
        previousByPID = nextByPID

        computedSamples.sort { lhs, rhs in
            abs(lhs.diskWriteRateBps - rhs.diskWriteRateBps) > 1.0
                ? lhs.diskWriteRateBps > rhs.diskWriteRateBps
                : lhs.diskWrittenBytes > rhs.diskWrittenBytes
        }
        let topProcesses = Array(computedSamples.prefix(4))

        return RateSnapshot(
            totalDiskRateBps: totalDiskRate, totalLogicalRateBps: totalLogicalRate,
            totalDiskWrittenBytes: totalDiskBytes, totalLogicalWrittenBytes: totalLogicalBytes,
            topProcesses: topProcesses
        )
    }

    private func resolveSampleRatesLocked(
        for sample: DiskWriteProcessSample,
        elapsedSec: TimeInterval?
    ) -> (diskRate: Double, logicalRate: Double) {
        guard let elapsedSec, elapsedSec > 0.1, let prev = previousByPID[sample.pid] else {
            return (0, 0)
        }
        let diskRate = sample.diskWrittenBytes >= prev.diskWrittenBytes
            ? Double(sample.diskWrittenBytes - prev.diskWrittenBytes) / elapsedSec
            : 0
        let logicalRate = sample.logicalWrittenBytes >= prev.logicalWrittenBytes
            ? Double(sample.logicalWrittenBytes - prev.logicalWrittenBytes) / elapsedSec
            : 0
        return (diskRate, logicalRate)
    }

    private func evaluateBreachAndRecoveryLocked(
        rateBps: Double,
        now: Date,
        config: DiskWriteAlertConfig,
        isAffectedVersion: Bool
    ) {
        let warningThreshold = config.effectiveWarningRateBps(isAffectedVersion: isAffectedVersion)
        let criticalThreshold = config.effectiveCriticalRateBps
        if rateBps >= warningThreshold {
            consecutiveBreachCount += 1
            breachStartDate = breachStartDate ?? now
            recoveryStartDate = nil
            peakRateBps = max(peakRateBps, rateBps)
            if rateBps >= config.instantCriticalRateBps {
                activeLevel = .critical
            } else if consecutiveBreachCount >= DiskWriteAlertConfig.requiredConsecutiveBreaches {
                activeLevel = (rateBps >= criticalThreshold || activeLevel == .critical) ? .critical : .warning
            }
            return
        }
        guard activeLevel >= .warning else {
            consecutiveBreachCount = 0; breachStartDate = nil; recoveryStartDate = nil; peakRateBps = 0
            return
        }
        peakRateBps = max(peakRateBps, rateBps)
        guard rateBps <= warningThreshold * 0.5 else { recoveryStartDate = nil; return }
        if let start = recoveryStartDate, now.timeIntervalSince(start) >= DiskWriteAlertConfig.recoveryHoldSec {
            activeLevel = .none; consecutiveBreachCount = 0; breachStartDate = nil; recoveryStartDate = nil; peakRateBps = 0
        } else if recoveryStartDate == nil {
            recoveryStartDate = now
        }
    }

    private func resolveSnoozedStateLocked(for level: DiskWriteAlertLevel, now: Date) -> Bool {
        guard level >= .warning, let snoozeState else {
            if level == .none {
                self.snoozeState = nil
            }
            return false
        }
        if now >= snoozeState.until || level > snoozeState.level {
            self.snoozeState = nil
            return false
        }
        return true
    }
}
