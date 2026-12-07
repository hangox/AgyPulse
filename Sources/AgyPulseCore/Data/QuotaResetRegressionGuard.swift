import Foundation

/// 配额重置周期单调防回退守卫（拦截上游抖动吐回早于已观测新周期的旧 resetTime，同时支持真实切号与 6 分钟超时放行）
public struct QuotaResetRegressionGuard: Sendable {
    /// 允许服务端对同一周期做 ±60 秒微调而不视为周期倒退
    public static let resetRegressionToleranceSec: TimeInterval = 60.0
    /// 覆盖本地 Language Server 约 5 分钟上游缓存周期；超过 6 分钟仍返回较早周期则放行，避免永久锁死
    public static let regressionHoldTimeoutSec: TimeInterval = 360.0
    /// 5h 短期配额池允许的合理重置跨度上限（5.5 小时，用于识别并自动解除被长周期模型污染的 5h 缓存）
    public static let maxReasonable5hHorizonSec: TimeInterval = 5.5 * 3600.0

    private var regressionFirstSeenByBucketId: [String: Date] = [:]

    /// 当前仍处于 6 分钟防回退拦截窗口内的配额桶 ID 列表
    public var activeHeldBucketIDs: [String] {
        regressionFirstSeenByBucketId.keys.sorted()
    }

    public init() {}

    /// 检查新响应中是否存在仍有效旧缓存被显著更早的 resetTime 倒退覆盖的风险
    public static func hasResetTimeRegression(
        previous: [QuotaBucket],
        incoming: [QuotaBucket],
        now: Date
    ) -> Bool {
        guard !previous.isEmpty else { return false }
        let previousById = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        return incoming.contains { bucket in
            guard let prev = previousById[bucket.id] else { return false }
            return isRegressedPair(previous: prev, incoming: bucket, now: now)
        }
    }

    /// 从 GetUserStatus JSON 提取内存级账号身份标识（仅用于识别切号，绝不落盘或输出日志）
    public static func extractAccountIdentityKey(from userStatusJSON: Data) -> String? {
        guard let decoded = try? JSONDecoder().decode(IdentityUserStatusEnvelope.self, from: userStatusJSON),
              let body = decoded.userStatus else {
            return nil
        }
        if let email = body.email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !email.isEmpty {
            return "email:\(email)"
        }
        if let name = body.name?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            return "name:\(name)"
        }
        return nil
    }

    /// 清空全部倒退计时状态（用于账号切换或端点重置）
    public mutating func reset() {
        regressionFirstSeenByBucketId.removeAll()
    }

    /// 按桶比对并拦截仍在保护期内的重置周期倒退，返回最终应采纳的配额列表
    public mutating func reconcile(
        previous: [QuotaBucket],
        incoming: [QuotaBucket],
        now: Date
    ) -> [QuotaBucket] {
        guard !previous.isEmpty else {
            reset()
            return incoming
        }
        let previousById = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        return incoming.map { bucket in
            reconcileSingleBucket(bucket, previousById: previousById, now: now)
        }
    }
}

private extension QuotaResetRegressionGuard {
    static func isRegressedPair(
        previous: QuotaBucket,
        incoming: QuotaBucket,
        now: Date
    ) -> Bool {
        guard let prevDate = parsedResetDate(previous.resetTime),
              prevDate > now,
              let nextDate = parsedResetDate(incoming.resetTime) else {
            return false
        }
        // 若 5h 旧缓存已被长周期异常数据（如 > 5.5h）污染，而新数据处于合法 5h 窗口内，则立即放行自愈纠偏
        if previous.window.lowercased() == "5h",
           prevDate.timeIntervalSince(now) > maxReasonable5hHorizonSec,
           nextDate.timeIntervalSince(now) <= maxReasonable5hHorizonSec {
            return false
        }
        return nextDate.timeIntervalSince1970 < (prevDate.timeIntervalSince1970 - resetRegressionToleranceSec)
    }

    static func parsedResetDate(_ raw: String?) -> Date? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return TelemetryCopyFormatter.parseISO8601Date(trimmed)
    }

    mutating func reconcileSingleBucket(
        _ bucket: QuotaBucket,
        previousById: [String: QuotaBucket],
        now: Date
    ) -> QuotaBucket {
        guard let prevBucket = previousById[bucket.id],
              Self.isRegressedPair(previous: prevBucket, incoming: bucket, now: now) else {
            regressionFirstSeenByBucketId.removeValue(forKey: bucket.id)
            return bucket
        }

        let firstSeen = regressionFirstSeenByBucketId[bucket.id] ?? now
        regressionFirstSeenByBucketId[bucket.id] = firstSeen
        if now.timeIntervalSince(firstSeen) >= Self.regressionHoldTimeoutSec {
            regressionFirstSeenByBucketId.removeValue(forKey: bucket.id)
            return bucket
        }
        return prevBucket
    }
}

private struct IdentityUserStatusEnvelope: Decodable {
    let userStatus: IdentityUserStatusBody?
}

private struct IdentityUserStatusBody: Decodable {
    let email: String?
    let name: String?
}
