import Foundation

/// 面向老用户升级展示的新功能提示标识
public enum FeatureAnnouncementID: String, Codable, CaseIterable, Sendable, Identifiable {
    case claudeWeeklyCycleAutoActivation = "claude_weekly_cycle_auto_activation_v1"

    public var id: String { rawValue }
}

/// 新功能提示已读状态持久化模型
public struct FeatureAnnouncementState: Codable, Equatable, Sendable {
    public var seenFeatureIDs: Set<String>

    public static let initial = FeatureAnnouncementState(seenFeatureIDs: [])

    public init(seenFeatureIDs: Set<String> = []) {
        self.seenFeatureIDs = seenFeatureIDs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.seenFeatureIDs = try container.decodeIfPresent(Set<String>.self, forKey: .seenFeatureIDs) ?? []
    }
}

/// 新功能提示已读状态持久化仓（存储于 UserDefaults）
public final class FeatureAnnouncementStore: Sendable {
    public static let defaultStorageKey = "agypulse.featureAnnouncements.state.v1"

    nonisolated(unsafe) private let userDefaults: UserDefaults
    public let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = FeatureAnnouncementStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    /// 读取已读新功能状态
    public func load() -> FeatureAnnouncementState {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(FeatureAnnouncementState.self, from: data) else {
            return .initial
        }
        return decoded
    }

    /// 持久化保存已读新功能状态
    public func save(_ state: FeatureAnnouncementState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        userDefaults.set(data, forKey: storageKey)
    }

    /// 标记指定新功能列表为已读
    public func markSeen(_ ids: [FeatureAnnouncementID]) {
        var current = load()
        for id in ids {
            current.seenFeatureIDs.insert(id.rawValue)
        }
        save(current)
    }

    /// 标记当前版本全部新功能提示为已读（首次引导完成后调用，避免重复弹窗）
    public func markAllCurrentFeaturesSeen() {
        markSeen(FeatureAnnouncementID.allCases)
    }

    /// 清空已读记录（用于调试重置）
    public func reset() {
        userDefaults.removeObject(forKey: storageKey)
    }
}

/// 冷启动新功能提示决策结果
public enum FeatureAnnouncementLaunchDecision: Equatable, Sendable {
    case skip
    case show(features: [FeatureAnnouncementID])
}

/// 老用户新功能提示展示判定纯函数评估器
public enum FeatureAnnouncementPolicyEvaluator {
    /// 支持调试预览新功能提示窗口的启动参数
    public static let previewFlag = "--preview-whats-new"

    /// 根据引导决策、已读状态与启动参数，决定冷启动是否弹出新功能提示
    public static func evaluateLaunch(
        onboardingDecision: OnboardingLaunchDecision,
        savedState: FeatureAnnouncementState,
        currentFeatures: [FeatureAnnouncementID] = FeatureAnnouncementID.allCases,
        arguments: [String] = []
    ) -> FeatureAnnouncementLaunchDecision {
        if arguments.contains(previewFlag) {
            return .show(features: currentFeatures)
        }
        if case .show = onboardingDecision {
            return .skip
        }
        let unseen = currentFeatures.filter { !savedState.seenFeatureIDs.contains($0.rawValue) }
        guard !unseen.isEmpty else {
            return .skip
        }
        return .show(features: unseen)
    }
}
