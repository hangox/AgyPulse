import Foundation

/// 静态会话回顾（Recap）推理引擎模式
public enum SessionRecapEngineMode: String, Codable, Equatable, Sendable, CaseIterable {
    /// 复用本机 Antigravity CLI (`agy`)，免配置 API Key
    case antigravityCLI
    /// 复用本机 Codex CLI (`codex`)，免配置 API Key（独立 Codex 额度）
    case codexCLI
    /// 调用 OpenAI 兼容 HTTP 接口（支持自定义中转、DeepSeek、Flash-Lite 等）
    case openAICompatible
    /// 仅使用纯本地零耗时规则卡（最后一次问/答）
    case localOnly

    /// 设置页菜单显示名称
    public var displayTitle: String {
        switch self {
        case .antigravityCLI:
            return "Antigravity CLI"
        case .codexCLI:
            return "Codex CLI"
        case .openAICompatible:
            return L10n.tr("OpenAI 兼容 / 本地模型", en: "OpenAI-Compatible / Local")
        case .localOnly:
            return L10n.tr("仅本地摘要（免模型）", en: "Local Summary Only")
        }
    }

    /// 紧凑短名称
    public var shortTitle: String {
        switch self {
        case .antigravityCLI:
            return "agy CLI"
        case .codexCLI:
            return "codex CLI"
        case .openAICompatible:
            return L10n.tr("OpenAI / 本地", en: "OpenAI / Local")
        case .localOnly:
            return L10n.tr("仅本地", en: "Local")
        }
    }
}

/// 静态会话回顾（Recap）气泡取消显示时机
public enum SessionRecapDismissMode: String, Codable, Equatable, Sendable, CaseIterable {
    /// 切入空闲历史会话后常驻展示，直到该会话发出第一条新消息才收起
    case untilFirstMessage
    /// 按指定秒数自动淡出
    case fixedDuration
}

/// 设置页「气泡停留时长」单选预设项（含默认直到发出新消息与固定秒数）
public enum SessionRecapHoldOption: String, Equatable, Hashable, Sendable, CaseIterable {
    case untilFirstMessage
    case seconds3
    case seconds4Point5
    case seconds6

    /// 设置页下拉菜单展示文案
    public var displayTitle: String {
        switch self {
        case .untilFirstMessage:
            return L10n.tr("直到发出新消息（默认）", en: "Until Next Message (Default)")
        case .seconds3:
            return "3.0s"
        case .seconds4Point5:
            return "4.5s"
        case .seconds6:
            return "6.0s"
        }
    }

    /// 对应固定秒数（常驻模式返回 nil）
    public var fixedSeconds: Double? {
        switch self {
        case .untilFirstMessage:
            return nil
        case .seconds3:
            return 3.0
        case .seconds4Point5:
            return 4.5
        case .seconds6:
            return 6.0
        }
    }

    /// 将持久化偏好映射为设置页单选项
    public static func from(preferences: SessionRecapPreferences) -> SessionRecapHoldOption {
        guard preferences.dismissMode == .fixedDuration else {
            return .untilFirstMessage
        }
        let fixedCases: [SessionRecapHoldOption] = [.seconds3, .seconds4Point5, .seconds6]
        return fixedCases.min { lhs, rhs in
            abs((lhs.fixedSeconds ?? 0) - preferences.holdDurationSec)
                < abs((rhs.fixedSeconds ?? 0) - preferences.holdDurationSec)
        } ?? .seconds4Point5
    }
}

/// 静态会话回顾（Recap）用户偏好设置（持久化于 UserDefaults）
public struct SessionRecapPreferences: Codable, Equatable, Sendable {
    public static let defaultAgyModel = "gemini-2.5-flash-low"
    public static let legacyDefaultAgyModel = "gpt-oss-120b-medium"
    public static let defaultCodexModel = SessionRecapCodexSupport.defaultCodexModel
    public static let defaultOpenAIModel = "gemini-2.5-flash-lite"
    public static let holdDurationPresets: [Double] = [3.0, 4.5, 6.0]
    public static let minHoldDurationSec: Double = 2.0
    public static let maxHoldDurationSec: Double = 10.0
    public static let defaultHoldDurationSec: Double = 4.5

    public var isEnabled: Bool
    public var engineMode: SessionRecapEngineMode
    public var agyCLIPath: String
    public var agyModel: String
    public var agyAutoFallbackEnabled: Bool
    public var codexCLIPath: String
    public var codexModel: String
    public var openAIBaseURL: String
    public var openAIModel: String
    public var pregenerateOnIdle: Bool
    public var holdDurationSec: Double
    public var dismissMode: SessionRecapDismissMode

    public static let defaultPreferences = SessionRecapPreferences()

    /// 实际生效的停留秒数（`nil` 表示常驻直到用户发出第一条新消息）
    public var effectiveHoldDurationSec: Double? {
        dismissMode == .untilFirstMessage ? nil : Self.clampHoldDuration(holdDurationSec)
    }

    public init(
        isEnabled: Bool = true,
        engineMode: SessionRecapEngineMode = .antigravityCLI,
        agyCLIPath: String = "",
        agyModel: String = SessionRecapPreferences.defaultAgyModel,
        openAIBaseURL: String = "",
        openAIModel: String = SessionRecapPreferences.defaultOpenAIModel,
        pregenerateOnIdle: Bool = true,
        holdDurationSec: Double = SessionRecapPreferences.defaultHoldDurationSec,
        agyAutoFallbackEnabled: Bool = true,
        dismissMode: SessionRecapDismissMode = .untilFirstMessage,
        codexCLIPath: String = "",
        codexModel: String = SessionRecapPreferences.defaultCodexModel
    ) {
        self.isEnabled = isEnabled
        self.engineMode = engineMode
        self.agyCLIPath = agyCLIPath
        self.agyModel = agyModel
        self.agyAutoFallbackEnabled = agyAutoFallbackEnabled
        self.codexCLIPath = codexCLIPath
        self.codexModel = codexModel
        self.openAIBaseURL = openAIBaseURL
        self.openAIModel = openAIModel
        self.pregenerateOnIdle = pregenerateOnIdle
        self.holdDurationSec = Self.clampHoldDuration(holdDurationSec)
        self.dismissMode = dismissMode
    }

    /// 向后兼容解码：缺失新字段时回退安全默认值，并将旧版默认独立模型与旧版默认 `4.5s` 无感迁移至新版默认值
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.engineMode = try container.decodeIfPresent(SessionRecapEngineMode.self, forKey: .engineMode)
            ?? .antigravityCLI
        self.agyCLIPath = try container.decodeIfPresent(String.self, forKey: .agyCLIPath) ?? ""
        let rawAutoFallback = try container.decodeIfPresent(Bool.self, forKey: .agyAutoFallbackEnabled)
        self.agyAutoFallbackEnabled = rawAutoFallback ?? true
        let decodedModel = try container.decodeIfPresent(String.self, forKey: .agyModel)
        let trimmedModel = decodedModel?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.agyModel = (rawAutoFallback == nil && trimmedModel == Self.legacyDefaultAgyModel)
            ? Self.defaultAgyModel
            : (decodedModel ?? Self.defaultAgyModel)
        self.codexCLIPath = try container.decodeIfPresent(String.self, forKey: .codexCLIPath) ?? ""
        self.codexModel = try container.decodeIfPresent(String.self, forKey: .codexModel)
            ?? Self.defaultCodexModel
        self.openAIBaseURL = try container.decodeIfPresent(String.self, forKey: .openAIBaseURL) ?? ""
        self.openAIModel = try container.decodeIfPresent(String.self, forKey: .openAIModel)
            ?? Self.defaultOpenAIModel
        self.pregenerateOnIdle = try container.decodeIfPresent(Bool.self, forKey: .pregenerateOnIdle) ?? true
        let rawHold = try container.decodeIfPresent(Double.self, forKey: .holdDurationSec)
        self.holdDurationSec = Self.clampHoldDuration(rawHold ?? Self.defaultHoldDurationSec)
        let rawDismissMode = try container.decodeIfPresent(SessionRecapDismissMode.self, forKey: .dismissMode)
        self.dismissMode = Self.resolveMigratedDismissMode(rawDismissMode: rawDismissMode, rawHold: rawHold)
    }

    private static func resolveMigratedDismissMode(
        rawDismissMode: SessionRecapDismissMode?,
        rawHold: Double?
    ) -> SessionRecapDismissMode {
        if let rawDismissMode {
            return rawDismissMode
        }
        guard let rawHold else {
            return .untilFirstMessage
        }
        let isLegacyDefault = abs(clampHoldDuration(rawHold) - defaultHoldDurationSec) < 0.01
        return isLegacyDefault ? .untilFirstMessage : .fixedDuration
    }

    /// 夹紧气泡停留秒数至安全范围（2.0 ... 10.0s）
    public static func clampHoldDuration(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return defaultHoldDurationSec }
        return min(max(seconds, minHoldDurationSec), maxHoldDurationSec)
    }

    /// 格式化停留时长显示文案（如 "4.5s"）
    public static func formatHoldDuration(_ seconds: Double) -> String {
        String(format: "%.1fs", clampHoldDuration(seconds))
    }
}

/// SessionRecapPreferences 持久化仓库
public final class SessionRecapPreferencesStore: Sendable {
    public static let defaultStorageKey = "agypulse.recap.preferences.v1"

    nonisolated(unsafe) private let userDefaults: UserDefaults
    public let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = SessionRecapPreferencesStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    public func load() -> SessionRecapPreferences {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(SessionRecapPreferences.self, from: data) else {
            return .defaultPreferences
        }
        if Self.needsLegacyMigrationWriteback(rawData: data, decoded: decoded) {
            save(decoded)
        }
        return decoded
    }

    private static func needsLegacyMigrationWriteback(rawData: Data, decoded: SessionRecapPreferences) -> Bool {
        guard let json = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            return false
        }
        let migratedHoldMode = json["dismissMode"] == nil && decoded.dismissMode == .untilFirstMessage
        let rawModel = (json["agyModel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let migratedModel = json["agyAutoFallbackEnabled"] == nil
            && rawModel == SessionRecapPreferences.legacyDefaultAgyModel
            && decoded.agyModel == SessionRecapPreferences.defaultAgyModel
        return migratedHoldMode || migratedModel
    }

    public func save(_ preferences: SessionRecapPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        userDefaults.set(data, forKey: storageKey)
    }

    @discardableResult
    public func resetToDefault() -> SessionRecapPreferences {
        let fallback = SessionRecapPreferences.defaultPreferences
        save(fallback)
        return fallback
    }
}

/// 单条落盘 Recap 缓存记录（与 conversationId + lastStepIdx 绑定失效）
public struct SessionRecapCacheEntry: Codable, Equatable, Sendable {
    public var conversationId: String
    public var lastStepIdx: Int
    public var summary: String
    public var engineLabel: String
    public var updatedAtEpochSec: Double

    public init(
        conversationId: String,
        lastStepIdx: Int,
        summary: String,
        engineLabel: String,
        updatedAtEpochSec: Double
    ) {
        self.conversationId = conversationId
        self.lastStepIdx = lastStepIdx
        self.summary = summary
        self.engineLabel = engineLabel
        self.updatedAtEpochSec = updatedAtEpochSec
    }
}

/// 供 Recap 提示词构造使用的单轮对话片段
public struct SessionRecapTurn: Codable, Equatable, Sendable {
    public var roleLabel: String
    public var text: String

    public init(roleLabel: String, text: String) {
        self.roleLabel = roleLabel
        self.text = text
    }
}

/// 从会话 SQLite 与摘要库只读提炼出的静态会话结构化上下文
public struct SessionRecapContext: Equatable, Sendable {
    public var conversationId: String
    public var title: String
    public var workspaceName: String
    public var lastModifiedEpochSec: Double
    public var lastStepIdx: Int
    public var totalSteps: Int
    public var activeModelShort: String
    public var isPlanExecute: Bool
    public var contextTokens: Int
    public var contextRatio: Double
    public var severity: ContextRingSeverity
    public var lastUserPrompt: String
    public var lastActionBadge: String?
    public var lastActionSummary: String
    public var recentTurns: [SessionRecapTurn]

    public init(
        conversationId: String,
        title: String,
        workspaceName: String,
        lastModifiedEpochSec: Double,
        lastStepIdx: Int,
        totalSteps: Int,
        activeModelShort: String,
        isPlanExecute: Bool,
        contextTokens: Int,
        contextRatio: Double,
        severity: ContextRingSeverity,
        lastUserPrompt: String,
        lastActionBadge: String?,
        lastActionSummary: String,
        recentTurns: [SessionRecapTurn]
    ) {
        self.conversationId = conversationId
        self.title = title
        self.workspaceName = workspaceName
        self.lastModifiedEpochSec = lastModifiedEpochSec
        self.lastStepIdx = lastStepIdx
        self.totalSteps = totalSteps
        self.activeModelShort = activeModelShort
        self.isPlanExecute = isPlanExecute
        self.contextTokens = contextTokens
        self.contextRatio = contextRatio
        self.severity = severity
        self.lastUserPrompt = lastUserPrompt
        self.lastActionBadge = lastActionBadge
        self.lastActionSummary = lastActionSummary
        self.recentTurns = recentTurns
    }
}
