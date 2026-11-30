import Foundation

/// 解析 Antigravity `language_server.log` 中的安全监控增量行（纯状态机，无文件 IO）
public struct BackgroundAuditLogParser: Sendable {
    static let maxReasonLength = 160
    static let reasonMatchWindowSec: TimeInterval = 1.5
    static let precheckWindowSec: TimeInterval = 15.0
    static let maxPendingQueueCount = 16

    fileprivate struct LightStartRecord {
        let timestamp: Date
        let monitorName: String
    }

    fileprivate struct FailedPrecheckRecord {
        let timestamp: Date
        let monitorName: String
        let precheckStartTime: Date?
        let rawReason: String
    }

    fileprivate struct PendingReason {
        let timestamp: Date
        let targetMonitorName: String?
        let precheckStartTime: Date?
        let stepNumber: Int?
        let summary: String
        let isFailOpenTimeout: Bool
    }

    fileprivate struct PendingAuditStart {
        let timestamp: Date
        let monitorName: String
        let precheckStartTime: Date?
        let stepNumber: Int?
        let reasonSummary: String?
        let isFailOpenTimeout: Bool
    }

    struct MonitorFinishedMatch {
        let monitorName: String
        let triggered: Bool
        let rawReason: String
        let durationSec: Double?
    }

    /// 跨行回填模型名或结束耗时时的更新载荷
    public struct EventBackfillUpdate: Sendable {
        public let monitorName: String
        public let modelName: String?
        public let completedAt: Date?
        public let durationSec: Double?
    }

    private var lightStartByGid: [String: LightStartRecord] = [:]
    private var recentLightStarts: [LightStartRecord] = []
    private var lastFailedPrecheckByMonitor: [String: FailedPrecheckRecord] = [:]
    private var pendingReasons: [PendingReason] = []
    private var pendingStartByKey: [String: PendingAuditStart] = [:]
    private let calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    /// 解析一批新增日志行，返回新生成的重型复审事件；若后续行补全了 modelName 或 duration，同步回调更新历史事件
    public mutating func ingestLines(
        _ lines: [String],
        referenceDate: Date = Date(),
        updateEventHandler: ((EventBackfillUpdate) -> Void)? = nil
    ) -> [BackgroundAuditEvent] {
        var emitted: [BackgroundAuditEvent] = []
        for rawLine in lines {
            processLine(
                rawLine,
                referenceDate: referenceDate,
                emitted: &emitted,
                updateEventHandler: updateEventHandler
            )
        }
        return emitted
    }

    /// 兼容仅关心 modelName 回填的旧调用方
    public mutating func ingestLines(
        _ lines: [String],
        referenceDate: Date = Date(),
        updateModelHandler: ((String, String) -> Void)?
    ) -> [BackgroundAuditEvent] {
        ingestLines(lines, referenceDate: referenceDate) { update in
            if let modelName = update.modelName {
                updateModelHandler?(update.monitorName, modelName)
            }
        }
    }
}

// MARK: - 单行解析状态机

private extension BackgroundAuditLogParser {
    mutating func processLine(
        _ rawLine: String,
        referenceDate: Date,
        emitted: inout [BackgroundAuditEvent],
        updateEventHandler: ((EventBackfillUpdate) -> Void)?
    ) {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty,
              let timestamp = Self.parseGlogTimestamp(in: line, referenceDate: referenceDate, calendar: calendar) else {
            return
        }
        let gid = Self.parseGoroutineId(in: line)

        if handleParentFailedLine(line: line, timestamp: timestamp) { return }
        if handleLightFinishedLine(line: line, timestamp: timestamp) { return }
        if handleStartingEvaluationLine(line: line, timestamp: timestamp, gid: gid) { return }
        if handleTrajectoryFormattedLine(line: line, timestamp: timestamp, gid: gid, emitted: &emitted) { return }
        if handleCallingLLMLine(line: line, emitted: &emitted, updateEventHandler: updateEventHandler) { return }
        handleHeavyFinishedLine(line: line, timestamp: timestamp, emitted: &emitted, updateEventHandler: updateEventHandler)
    }

    mutating func handleParentFailedLine(line: String, timestamp: Date) -> Bool {
        guard let parentFail = Self.parseParentFailedLine(from: line) else { return false }
        let failed = lastFailedPrecheckByMonitor.removeValue(forKey: parentFail.parentMonitor)
        let precheckStart: Date?
        if let failed, timestamp.timeIntervalSince(failed.timestamp) <= 2.0 {
            precheckStart = failed.precheckStartTime
        } else {
            precheckStart = resolveRecentLightStart(monitorName: parentFail.parentMonitor, at: timestamp)
        }
        let summary = L10n.tr(
            "初审超时/异常，自动升级复审",
            en: "Pre-check timeout/error, escalated to full audit"
        )
        enqueuePendingReason(
            PendingReason(
                timestamp: timestamp,
                targetMonitorName: parentFail.monitorName,
                precheckStartTime: precheckStart,
                stepNumber: nil,
                summary: summary,
                isFailOpenTimeout: true
            ),
            at: timestamp
        )
        return true
    }

    mutating func handleLightFinishedLine(line: String, timestamp: Date) -> Bool {
        guard let finished = Self.parseMonitorFinished(from: line),
              Self.isLightweightMonitor(finished.monitorName) else {
            return false
        }
        let precheckStart = resolveRecentLightStart(monitorName: finished.monitorName, at: timestamp)
        if finished.triggered {
            let stepNum = Self.extractStepNumber(from: finished.rawReason)
            let summary = Self.cleanReasonText(finished.rawReason)
            enqueuePendingReason(
                PendingReason(
                    timestamp: timestamp,
                    targetMonitorName: nil,
                    precheckStartTime: precheckStart,
                    stepNumber: stepNum,
                    summary: summary.isEmpty ? finished.rawReason : summary,
                    isFailOpenTimeout: false
                ),
                at: timestamp
            )
        } else if finished.rawReason.lowercased().hasPrefix("failed:") {
            lastFailedPrecheckByMonitor[finished.monitorName] = FailedPrecheckRecord(
                timestamp: timestamp,
                monitorName: finished.monitorName,
                precheckStartTime: precheckStart,
                rawReason: finished.rawReason
            )
        }
        return true
    }

    mutating func handleStartingEvaluationLine(line: String, timestamp: Date, gid: String?) -> Bool {
        guard let monitorName = Self.parseStartingEvaluationMonitor(from: line) else {
            return false
        }
        if Self.isLightweightMonitor(monitorName) {
            let record = LightStartRecord(timestamp: timestamp, monitorName: monitorName)
            if let gid { lightStartByGid[gid] = record }
            recentLightStarts.append(record)
            pruneLightStarts(before: timestamp)
            return true
        }

        let matched = consumeMatchingPendingReason(for: monitorName, at: timestamp)
        let key = Self.pendingKey(monitorName: monitorName, gid: gid)
        pendingStartByKey[key] = PendingAuditStart(
            timestamp: timestamp,
            monitorName: monitorName,
            precheckStartTime: matched?.precheckStartTime,
            stepNumber: matched?.stepNumber,
            reasonSummary: matched?.summary,
            isFailOpenTimeout: matched?.isFailOpenTimeout ?? false
        )
        return true
    }

    mutating func handleTrajectoryFormattedLine(
        line: String,
        timestamp: Date,
        gid: String?,
        emitted: inout [BackgroundAuditEvent]
    ) -> Bool {
        guard let formatted = Self.parseTrajectoryFormatted(from: line),
              !Self.isLightweightMonitor(formatted.monitorName) else {
            return false
        }
        let pending = takePendingAuditStart(monitorName: formatted.monitorName, gid: gid, at: timestamp)
        let fallback = pending == nil ? consumeMatchingPendingReason(for: formatted.monitorName, at: timestamp) : nil
        let event = BackgroundAuditEvent(
            timestamp: pending?.timestamp ?? timestamp,
            monitorName: formatted.monitorName,
            trajectoryChars: formatted.charCount,
            estimatedTokens: BackgroundAuditAlertEvaluator.estimateTokens(fromChars: formatted.charCount),
            stepNumber: pending?.stepNumber ?? fallback?.stepNumber,
            reasonSummary: pending?.reasonSummary ?? fallback?.summary,
            modelName: nil,
            precheckStartTime: pending?.precheckStartTime ?? fallback?.precheckStartTime,
            completedAt: nil,
            durationSec: nil,
            isFailOpenTimeout: pending?.isFailOpenTimeout ?? fallback?.isFailOpenTimeout ?? false
        )
        emitted.append(event)
        return true
    }

    mutating func handleCallingLLMLine(
        line: String,
        emitted: inout [BackgroundAuditEvent],
        updateEventHandler: ((EventBackfillUpdate) -> Void)?
    ) -> Bool {
        guard let modelCall = Self.parseCallingLLM(from: line),
              !Self.isLightweightMonitor(modelCall.monitorName) else {
            return false
        }
        if let idx = emitted.lastIndex(where: { $0.monitorName == modelCall.monitorName && $0.modelName == nil }) {
            emitted[idx].modelName = modelCall.modelName
        } else {
            updateEventHandler?(
                EventBackfillUpdate(
                    monitorName: modelCall.monitorName,
                    modelName: modelCall.modelName,
                    completedAt: nil,
                    durationSec: nil
                )
            )
        }
        return true
    }

    mutating func handleHeavyFinishedLine(
        line: String,
        timestamp: Date,
        emitted: inout [BackgroundAuditEvent],
        updateEventHandler: ((EventBackfillUpdate) -> Void)?
    ) {
        guard let finished = Self.parseMonitorFinished(from: line),
              !Self.isLightweightMonitor(finished.monitorName),
              finished.monitorName != "agy_tool_safety" else {
            return
        }
        if let idx = emitted.lastIndex(where: { $0.monitorName == finished.monitorName && $0.completedAt == nil }) {
            emitted[idx].completedAt = timestamp
            if let duration = finished.durationSec {
                emitted[idx].durationSec = duration
            }
        } else {
            updateEventHandler?(
                EventBackfillUpdate(
                    monitorName: finished.monitorName,
                    modelName: nil,
                    completedAt: timestamp,
                    durationSec: finished.durationSec
                )
            )
        }
    }

    mutating func resolveRecentLightStart(monitorName: String, at timestamp: Date) -> Date? {
        pruneLightStarts(before: timestamp)
        for item in recentLightStarts.reversed() where item.monitorName == monitorName {
            let delta = timestamp.timeIntervalSince(item.timestamp)
            if delta >= -0.2 && delta <= Self.precheckWindowSec {
                return item.timestamp
            }
        }
        return nil
    }

    mutating func pruneLightStarts(before timestamp: Date) {
        recentLightStarts.removeAll { timestamp.timeIntervalSince($0.timestamp) > Self.precheckWindowSec }
        if recentLightStarts.count > Self.maxPendingQueueCount {
            recentLightStarts.removeFirst(recentLightStarts.count - Self.maxPendingQueueCount)
        }
        lightStartByGid = lightStartByGid.filter { timestamp.timeIntervalSince($0.value.timestamp) <= Self.precheckWindowSec }
    }

    mutating func enqueuePendingReason(_ reason: PendingReason, at timestamp: Date) {
        pendingReasons.removeAll { timestamp.timeIntervalSince($0.timestamp) > 3.0 }
        pendingReasons.append(reason)
        if pendingReasons.count > Self.maxPendingQueueCount {
            pendingReasons.removeFirst(pendingReasons.count - Self.maxPendingQueueCount)
        }
    }

    mutating func consumeMatchingPendingReason(for monitorName: String, at timestamp: Date) -> PendingReason? {
        pendingReasons.removeAll { timestamp.timeIntervalSince($0.timestamp) > 3.0 }
        if let idx = pendingReasons.lastIndex(where: { item in
            let delta = timestamp.timeIntervalSince(item.timestamp)
            let matchesTarget = item.targetMonitorName == nil || item.targetMonitorName == monitorName
            return matchesTarget && delta >= -0.2 && delta <= Self.reasonMatchWindowSec
        }) {
            return pendingReasons.remove(at: idx)
        }
        return nil
    }

    mutating func takePendingAuditStart(monitorName: String, gid: String?, at timestamp: Date) -> PendingAuditStart? {
        let exactKey = Self.pendingKey(monitorName: monitorName, gid: gid)
        if let exact = pendingStartByKey.removeValue(forKey: exactKey) {
            return exact
        }
        let fallbackKey = Self.pendingKey(monitorName: monitorName, gid: nil)
        if let fallback = pendingStartByKey.removeValue(forKey: fallbackKey) {
            return fallback
        }
        pendingStartByKey = pendingStartByKey.filter { timestamp.timeIntervalSince($0.value.timestamp) <= 10.0 }
        return nil
    }

    static func pendingKey(monitorName: String, gid: String?) -> String {
        guard let gid, !gid.isEmpty else { return monitorName }
        return "\(monitorName)#\(gid)"
    }

    static func isLightweightMonitor(_ name: String) -> Bool {
        name.lowercased().contains("flash_lite")
    }
}
