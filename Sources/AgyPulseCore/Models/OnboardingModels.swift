import Foundation

/// 首次启动引导流程的 4 个固定步骤
public enum OnboardingStep: Int, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    /// 第 1 步：欢迎与本地只读环境自检
    case welcome = 0
    /// 第 2 步：辅助功能与录屏反色权限引导
    case permissions = 1
    /// 第 3 步：高频形态、停靠位置与液态玻璃质感选配
    case customize = 2
    /// 第 4 步：开机启动、显隐模式与快速上手指南
    case ready = 3

    public var id: Int { rawValue }

    /// 步骤短标题（用于辅助功能与状态追踪）
    public var displayTitle: String {
        switch self {
        case .welcome:
            return L10n.tr("欢迎与自检", en: "Welcome & Check")
        case .permissions:
            return L10n.tr("系统权限", en: "Permissions")
        case .customize:
            return L10n.tr("形态与质感", en: "Style & Glass")
        case .ready:
            return L10n.tr("准备就绪", en: "Ready")
        }
    }

    /// 底部主按钮的 macOS 原生短动词文案
    public var primaryButtonTitle: String {
        switch self {
        case .welcome:
            return L10n.tr("开始配置", en: "Get Started")
        case .permissions, .customize:
            return L10n.tr("继续", en: "Continue")
        case .ready:
            return L10n.tr("完成并启动", en: "Finish & Launch")
        }
    }

    /// 上一步（第 1 步返回 nil）
    public var previous: OnboardingStep? {
        OnboardingStep(rawValue: rawValue - 1)
    }

    /// 下一步（最后一步返回 nil）
    public var next: OnboardingStep? {
        OnboardingStep(rawValue: rawValue + 1)
    }
}

/// 首次启动引导的持久化状态（存储于 UserDefaults）
public struct OnboardingState: Codable, Equatable, Sendable {
    /// 当前引导流程的架构版本号（仅在未来新增破坏性必备引导时递增）
    public static let currentSchemaVersion = 1

    public var completedVersion: Int
    public var isSkipped: Bool
    public var inProgress: Bool
    public var lastStep: OnboardingStep

    public static let initial = OnboardingState(
        completedVersion: 0,
        isSkipped: false,
        inProgress: false,
        lastStep: .welcome
    )

    public init(
        completedVersion: Int = 0,
        isSkipped: Bool = false,
        inProgress: Bool = false,
        lastStep: OnboardingStep = .welcome
    ) {
        self.completedVersion = completedVersion
        self.isSkipped = isSkipped
        self.inProgress = inProgress
        self.lastStep = lastStep
    }
}

/// 老版本用户存量痕迹快照（用于在无新引导记录时防误弹）
public struct OnboardingLegacyPresence: Equatable, Sendable {
    public var hasDropletPreferences: Bool
    public var hasDockAnchor: Bool
    public var hasRecapPreferences: Bool
    public var hasSettingsSection: Bool
    public var isAccessibilityTrusted: Bool

    /// 是否命中任意一项老版本持久化设置键
    public var hasAnyLegacyPreference: Bool {
        hasDropletPreferences || hasDockAnchor || hasRecapPreferences || hasSettingsSection
    }

    public init(
        hasDropletPreferences: Bool = false,
        hasDockAnchor: Bool = false,
        hasRecapPreferences: Bool = false,
        hasSettingsSection: Bool = false,
        isAccessibilityTrusted: Bool = false
    ) {
        self.hasDropletPreferences = hasDropletPreferences
        self.hasDockAnchor = hasDockAnchor
        self.hasRecapPreferences = hasRecapPreferences
        self.hasSettingsSection = hasSettingsSection
        self.isAccessibilityTrusted = isAccessibilityTrusted
    }
}

/// 冷启动引导决策结果
public enum OnboardingLaunchDecision: Equatable, Sendable {
    /// 展示引导窗（标明起始步骤与是否从重启续接恢复）
    case show(initialStep: OnboardingStep, isResumed: Bool)
    /// 直接跳过引导进入伴随态（必要时静默写入已完成标记）
    case skip(shouldPersistSilentCompletion: Bool)
}

/// 首次启动引导判定纯函数评估器（无 UI 依赖，100% 可单测）
public enum OnboardingPolicyEvaluator {
    /// 支持调试强制重开的命令行参数
    public static let forceShowFlag = "--show-onboarding"
    /// 支持重置引导状态后重新展示的命令行参数
    public static let resetAndShowFlag = "--reset-onboarding"

    /// 根据持久化状态、老用户存量痕迹与启动参数，决定冷启动是否弹出引导窗及起始步骤
    public static func evaluateLaunch(
        savedState: OnboardingState?,
        legacyPresence: OnboardingLegacyPresence,
        currentVersion: Int = OnboardingState.currentSchemaVersion,
        arguments: [String] = []
    ) -> OnboardingLaunchDecision {
        let shouldReset = arguments.contains(resetAndShowFlag)
        let shouldForceShow = arguments.contains(forceShowFlag)
        if shouldReset || shouldForceShow {
            return .show(initialStep: .welcome, isResumed: false)
        }

        if let state = savedState {
            if state.inProgress {
                return .show(initialStep: state.lastStep, isResumed: true)
            }
            if state.completedVersion >= currentVersion || state.isSkipped {
                return .skip(shouldPersistSilentCompletion: false)
            }
        }

        if savedState == nil,
           legacyPresence.hasAnyLegacyPreference,
           legacyPresence.isAccessibilityTrusted {
            return .skip(shouldPersistSilentCompletion: true)
        }

        return .show(initialStep: .welcome, isResumed: false)
    }

    /// 计算引导完成或跳过后的目标持久化状态
    public static func makeCompletedState(
        isSkipped: Bool,
        lastStep: OnboardingStep,
        version: Int = OnboardingState.currentSchemaVersion
    ) -> OnboardingState {
        OnboardingState(
            completedVersion: version,
            isSkipped: isSkipped,
            inProgress: false,
            lastStep: lastStep
        )
    }

    /// 计算引导进行中切步时的实时持久化状态（支持录屏权限触发重启后原位续接）
    public static func makeInProgressState(step: OnboardingStep) -> OnboardingState {
        OnboardingState(
            completedVersion: 0,
            isSkipped: false,
            inProgress: true,
            lastStep: step
        )
    }
}

/// 首次启动引导持久化仓库
public final class OnboardingStore: Sendable {
    public static let defaultStorageKey = "agypulse.onboarding.state.v1"

    /// 老版本存量 UserDefaults 键清单（任一存在且具备辅助功能权限即判定为老用户升级）
    public static let legacyStorageKeys: [String] = [
        DropletPreferencesStore.defaultStorageKey,
        DockAnchorStore.defaultStorageKey,
        SessionRecapPreferencesStore.defaultStorageKey,
        SettingsNavigationStore.defaultStorageKey,
    ]

    /// UserDefaults 本身支持跨线程读写安全，允许单测注入独立 suite
    nonisolated(unsafe) private let userDefaults: UserDefaults
    public let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = OnboardingStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    /// 读取持久化的引导状态；尚未写入过任何记录时返回 nil
    public func load() -> OnboardingState? {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(OnboardingState.self, from: data) else {
            return nil
        }
        return decoded
    }

    /// 持久化保存引导状态
    public func save(_ state: OnboardingState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        userDefaults.set(data, forKey: storageKey)
    }

    /// 清除引导记录（用于调试重置）
    public func reset() {
        userDefaults.removeObject(forKey: storageKey)
    }

    /// 检测当前 UserDefaults 中是否存在老用户存量偏好键
    public func detectLegacyPresence(isAccessibilityTrusted: Bool) -> OnboardingLegacyPresence {
        OnboardingLegacyPresence(
            hasDropletPreferences: userDefaults.object(forKey: DropletPreferencesStore.defaultStorageKey) != nil,
            hasDockAnchor: userDefaults.object(forKey: DockAnchorStore.defaultStorageKey) != nil,
            hasRecapPreferences: userDefaults.object(forKey: SessionRecapPreferencesStore.defaultStorageKey) != nil,
            hasSettingsSection: userDefaults.object(forKey: SettingsNavigationStore.defaultStorageKey) != nil,
            isAccessibilityTrusted: isAccessibilityTrusted
        )
    }
}
