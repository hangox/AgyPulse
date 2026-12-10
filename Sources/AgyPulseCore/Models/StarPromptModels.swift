import Foundation

/// 求 Star 轻提示的处理状态（永久持久化，绝不重复打扰用户）
public enum StarPromptDisposition: String, Codable, Equatable, Sendable {
    case pending
    case starred
    case dismissed
}

/// 求 Star 活跃度累计与提示状态模型
public struct StarPromptState: Codable, Equatable, Sendable {
    public var activeDayKeys: [String]
    public var trackedSessionIds: [String]
    public var disposition: StarPromptDisposition
    public var updatedAtEpochSec: Double

    public static let empty = StarPromptState(
        activeDayKeys: [],
        trackedSessionIds: [],
        disposition: .pending,
        updatedAtEpochSec: 0
    )

    public init(
        activeDayKeys: [String] = [],
        trackedSessionIds: [String] = [],
        disposition: StarPromptDisposition = .pending,
        updatedAtEpochSec: Double = 0
    ) {
        self.activeDayKeys = activeDayKeys
        self.trackedSessionIds = trackedSessionIds
        self.disposition = disposition
        self.updatedAtEpochSec = updatedAtEpochSec
    }
}

/// 求 Star 展示门槛、去重累计与切回彩蛋触发判定（纯逻辑无 UI 副作用）
public enum StarPromptPolicy: Sendable {
    /// 至少累计 3 个真实使用日
    public static let minimumActiveDays = 3
    /// 至少真实跟踪过 10 个有效会话
    public static let minimumTrackedSessions = 10
    /// 点击「去点 Star」后切回 Antigravity 触发桌宠星星庆祝的有效时间窗（3 分钟）
    public static let starThanksCelebrationWindowSec: TimeInterval = 180
    /// 本地记录的最大去重活跃日容量
    public static let maxTrackedDayKeys = 30
    /// 本地记录的最大去重会话 ID 容量
    public static let maxTrackedSessionIds = 64

    /// 生成本地日历 YYYY-MM-DD 键（用于跨天活跃去重）
    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let day = components.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// 累计一次真实宿主会话活跃记录；仅在 pending 状态下增量去重，已响应或关闭后零写入
    public static func recordActivity(
        in state: StarPromptState,
        conversationId: String?,
        date: Date = Date(),
        calendar: Calendar = .current
    ) -> (state: StarPromptState, changed: Bool) {
        guard state.disposition == .pending else {
            return (state, false)
        }

        let normalizedId = conversationId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !normalizedId.isEmpty, normalizedId != "__blank__" else {
            return (state, false)
        }

        var next = state
        var changed = false

        let todayKey = dayKey(for: date, calendar: calendar)
        if !next.activeDayKeys.contains(todayKey) {
            next.activeDayKeys.append(todayKey)
            if next.activeDayKeys.count > maxTrackedDayKeys {
                next.activeDayKeys.removeFirst(next.activeDayKeys.count - maxTrackedDayKeys)
            }
            changed = true
        }

        if !next.trackedSessionIds.contains(normalizedId) {
            next.trackedSessionIds.append(normalizedId)
            if next.trackedSessionIds.count > maxTrackedSessionIds {
                next.trackedSessionIds.removeFirst(next.trackedSessionIds.count - maxTrackedSessionIds)
            }
            changed = true
        }

        if changed {
            next.updatedAtEpochSec = date.timeIntervalSince1970
        }
        return (next, changed)
    }

    /// 判断菜单栏控台顶部是否应显示高好感求 Star 横幅（严格让位于更新提醒、权限告警与引导）
    public static func shouldShowMenuBarBanner(
        state: StarPromptState,
        hasPendingUpdate: Bool,
        isAccessibilityTrusted: Bool,
        isOnboardingActive: Bool = false
    ) -> Bool {
        guard state.disposition == .pending,
              !hasPendingUpdate,
              isAccessibilityTrusted,
              !isOnboardingActive else {
            return false
        }
        return state.activeDayKeys.count >= minimumActiveDays
            && state.trackedSessionIds.count >= minimumTrackedSessions
    }

    /// 判断切回 Antigravity 前台时是否应触发「感谢点 Star」桌宠庆祝彩蛋
    public static func shouldTriggerPendingThanks(
        pendingExpiresAt: Date?,
        now: Date,
        switchedToAntigravityFront: Bool,
        isManuallyHidden: Bool
    ) -> Bool {
        guard switchedToAntigravityFront,
              !isManuallyHidden,
              let pendingExpiresAt else {
            return false
        }
        return now <= pendingExpiresAt
    }
}

/// 求 Star 提示状态持久化仓库
public final class StarPromptStore: Sendable {
    public static let defaultStorageKey = "agypulse.starPrompt.state.v1"

    /// UserDefaults 本身支持跨线程安全读写，允许单测注入独立 suite
    nonisolated(unsafe) private let userDefaults: UserDefaults
    public let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = StarPromptStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    /// 读取持久化的求 Star 状态，缺失或损坏时回退 `.empty`
    public func load() -> StarPromptState {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(StarPromptState.self, from: data) else {
            return .empty
        }
        return decoded
    }

    /// 持久化保存求 Star 状态
    public func save(_ state: StarPromptState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        userDefaults.set(data, forKey: storageKey)
    }

    /// 清除求 Star 本地状态（仅用于测试或显式重置）
    public func reset() {
        userDefaults.removeObject(forKey: storageKey)
    }
}
