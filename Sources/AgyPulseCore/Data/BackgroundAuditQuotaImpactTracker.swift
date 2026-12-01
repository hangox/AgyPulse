import Foundation

/// 后台安检对配额桶的实测与等效重跑影响评估结果
public struct BackgroundAuditQuotaImpact: Codable, Equatable, Sendable {
    public enum ObservationState: String, Codable, Equatable, Sendable {
        case measured
        case partial
        case historicalUnobserved
    }

    public let state: ObservationState
    public let quotaGroupName: String
    public let observedDrop5hPct: Double?
    public let observedDropWeeklyPct: Double?
    public let estimatedAudit5hPct: Double?
    public let estimatedAuditWeeklyPct: Double?
    public let measuredEventCount: Int
    public let totalEventCount: Int
    public let equivalentContextTurns: Double?

    public init(
        state: ObservationState,
        quotaGroupName: String,
        observedDrop5hPct: Double?,
        observedDropWeeklyPct: Double?,
        estimatedAudit5hPct: Double?,
        estimatedAuditWeeklyPct: Double?,
        measuredEventCount: Int,
        totalEventCount: Int,
        equivalentContextTurns: Double?
    ) {
        self.state = state
        self.quotaGroupName = quotaGroupName
        self.observedDrop5hPct = observedDrop5hPct
        self.observedDropWeeklyPct = observedDropWeeklyPct
        self.estimatedAudit5hPct = estimatedAudit5hPct
        self.estimatedAuditWeeklyPct = estimatedAuditWeeklyPct
        self.measuredEventCount = measuredEventCount
        self.totalEventCount = totalEventCount
        self.equivalentContextTurns = equivalentContextTurns
    }

    /// 观测窗口内已实测至少一个配额桶，且 5h 与 weekly 实测掉额均低于 0.05%
    public var hasNegligibleMeasuredDrop: Bool {
        guard state != .historicalUnobserved else { return false }
        guard observedDrop5hPct != nil || observedDropWeeklyPct != nil else { return false }
        return (observedDrop5hPct ?? 0) < 0.05 && (observedDropWeeklyPct ?? 0) < 0.05
    }
}

/// 单次（或合并稳定段）配额采样快照
public struct QuotaObservationSample: Equatable, Sendable {
    public var firstSeenAt: Date
    public var lastSeenAt: Date
    public var groupName: String
    public var remaining5hPct: Double?
    public var remainingWeeklyPct: Double?
    public var reset5h: String?
    public var resetWeekly: String?

    public init(
        firstSeenAt: Date,
        lastSeenAt: Date,
        groupName: String,
        remaining5hPct: Double?,
        remainingWeeklyPct: Double?,
        reset5h: String? = nil,
        resetWeekly: String? = nil
    ) {
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt
        self.groupName = groupName
        self.remaining5hPct = remaining5hPct
        self.remainingWeeklyPct = remainingWeeklyPct
        self.reset5h = reset5h
        self.resetWeekly = resetWeekly
    }

    func hasSameReadings(as other: QuotaObservationSample) -> Bool {
        groupName == other.groupName
            && remaining5hPct == other.remaining5hPct
            && remainingWeeklyPct == other.remainingWeeklyPct
            && reset5h == other.reset5h
            && resetWeekly == other.resetWeekly
    }
}

/// 在运行时连续记录本地配额变化，并结合安检时间窗评估实际额度占用
public struct BackgroundAuditQuotaImpactTracker: Sendable {
    private static let maxSamples = 360
    private static let eventLeadingToleranceSec: TimeInterval = 45.0
    private static let postAuditSettlingSec: TimeInterval = 15.0
    private static let resetJumpThresholdPct: Double = 0.5

    public private(set) var samples: [QuotaObservationSample] = []

    public init() {}

    /// 记录一次配额快照；若与最后一条采样读数一致则仅延长 lastSeenAt，返回是否触发有效状态变更
    @discardableResult
    public mutating func record(quotas: [QuotaBucket], at timestamp: Date = Date()) -> Bool {
        guard let sample = Self.extractTargetSample(from: quotas, at: timestamp) else {
            return false
        }
        if let lastIndex = samples.indices.last,
           samples[lastIndex].hasSameReadings(as: sample) {
            if timestamp > samples[lastIndex].lastSeenAt {
                samples[lastIndex].lastSeenAt = timestamp
            }
            return false
        }

        samples.append(sample)
        if samples.count > Self.maxSamples {
            samples.removeFirst(samples.count - Self.maxSamples)
        }
        return true
    }

    /// 结合已对齐事件、主会话安检占比与当前上下文规模，计算真实配额影响或等效重跑轮次
    public func evaluate(
        events: [BackgroundAuditEvent],
        shareRatio: Double,
        totalAuditTokens: Int,
        latestContextTokens: Int
    ) -> BackgroundAuditQuotaImpact? {
        guard !events.isEmpty else { return nil }

        let equivalentTurns: Double? = latestContextTokens > 0
            ? ProtobufWireDecoder.roundTo1(Double(totalAuditTokens) / Double(latestContextTokens))
            : nil
        let targetGroup = samples.last?.groupName ?? "Gemini"

        guard let firstSample = samples.first else {
            return makeHistoricalImpact(
                groupName: targetGroup, totalEventCount: events.count, equivalentTurns: equivalentTurns
            )
        }
        let cutoff = firstSample.firstSeenAt.addingTimeInterval(-Self.eventLeadingToleranceSec)
        let measuredEvents = events.filter { eventStart(of: $0) >= cutoff }
        guard !measuredEvents.isEmpty else {
            return makeHistoricalImpact(
                groupName: targetGroup, totalEventCount: events.count, equivalentTurns: equivalentTurns
            )
        }

        let windowStart = measuredEvents.map { eventStart(of: $0) }.min() ?? firstSample.firstSeenAt
        let windowEnd = measuredEvents.map { eventEnd(of: $0) }.max() ?? firstSample.lastSeenAt
        let slice = sliceWindowSamples(start: windowStart, end: windowEnd)

        let drop5h = computeMonotonicDrop(slice.map(\.remaining5hPct))
        let dropWeekly = computeMonotonicDrop(slice.map(\.remainingWeeklyPct))
        let clampedShare = min(max(shareRatio, 0), 1)

        return BackgroundAuditQuotaImpact(
            state: measuredEvents.count == events.count ? .measured : .partial,
            quotaGroupName: slice.last?.groupName ?? targetGroup,
            observedDrop5hPct: drop5h,
            observedDropWeeklyPct: dropWeekly,
            estimatedAudit5hPct: drop5h.map { ProtobufWireDecoder.roundTo2($0 * clampedShare) },
            estimatedAuditWeeklyPct: dropWeekly.map { ProtobufWireDecoder.roundTo2($0 * clampedShare) },
            measuredEventCount: measuredEvents.count,
            totalEventCount: events.count,
            equivalentContextTurns: equivalentTurns
        )
    }

    private func makeHistoricalImpact(
        groupName: String,
        totalEventCount: Int,
        equivalentTurns: Double?
    ) -> BackgroundAuditQuotaImpact {
        BackgroundAuditQuotaImpact(
            state: .historicalUnobserved,
            quotaGroupName: groupName,
            observedDrop5hPct: nil,
            observedDropWeeklyPct: nil,
            estimatedAudit5hPct: nil,
            estimatedAuditWeeklyPct: nil,
            measuredEventCount: 0,
            totalEventCount: totalEventCount,
            equivalentContextTurns: equivalentTurns
        )
    }
}

private extension BackgroundAuditQuotaImpactTracker {
    static func extractTargetSample(from quotas: [QuotaBucket], at timestamp: Date) -> QuotaObservationSample? {
        guard !quotas.isEmpty else { return nil }
        let geminiBuckets = quotas.filter { $0.group.localizedCaseInsensitiveContains("gemini") }
        let chosenBuckets = geminiBuckets.isEmpty
            ? quotas.filter { $0.group == quotas[0].group }
            : geminiBuckets
        guard let firstBucket = chosenBuckets.first else { return nil }

        let bucket5h = chosenBuckets.first { $0.window.localizedCaseInsensitiveContains("5h") }
        let bucketWeekly = chosenBuckets.first {
            let low = $0.window.lowercased()
            return low.contains("week") || low.contains("7d")
        }
        guard bucket5h != nil || bucketWeekly != nil else { return nil }

        return QuotaObservationSample(
            firstSeenAt: timestamp,
            lastSeenAt: timestamp,
            groupName: firstBucket.group.isEmpty ? "Gemini" : firstBucket.group,
            remaining5hPct: bucket5h?.exactRemainingPct,
            remainingWeeklyPct: bucketWeekly?.exactRemainingPct,
            reset5h: bucket5h?.resetTime,
            resetWeekly: bucketWeekly?.resetTime
        )
    }

    func eventStart(of event: BackgroundAuditEvent) -> Date {
        event.precheckStartTime ?? event.timestamp
    }

    func eventEnd(of event: BackgroundAuditEvent) -> Date {
        if let completedAt = event.completedAt {
            return completedAt
        }
        if let duration = event.durationSec, duration > 0 {
            return event.timestamp.addingTimeInterval(duration)
        }
        return event.timestamp
    }

    func sliceWindowSamples(start: Date, end: Date) -> [QuotaObservationSample] {
        guard !samples.isEmpty else { return [] }
        let startIdx = samples.lastIndex(where: { $0.firstSeenAt <= start }) ?? 0
        let settleTarget = end.addingTimeInterval(Self.postAuditSettlingSec)
        let endIdx = samples.firstIndex(where: { $0.firstSeenAt >= settleTarget }) ?? (samples.count - 1)
        let safeEnd = max(startIdx, endIdx)
        return Array(samples[startIdx ... safeEnd])
    }

    func computeMonotonicDrop(_ values: [Double?]) -> Double? {
        let nonNil = values.compactMap { $0 }
        guard !nonNil.isEmpty else { return nil }
        guard nonNil.count >= 2 else { return 0 }

        var totalDrop = 0.0
        for idx in 1 ..< nonNil.count {
            let prev = nonNil[idx - 1]
            let curr = nonNil[idx]
            if curr > prev + Self.resetJumpThresholdPct {
                // 发生窗口重置跳升，跳过该段避免负值污染
                continue
            }
            if prev > curr {
                totalDrop += (prev - curr)
            }
        }
        return ProtobufWireDecoder.roundTo2(totalDrop)
    }
}
