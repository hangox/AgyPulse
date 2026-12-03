import Foundation

/// 档位 2 安装与版本升级统计事件类型（严格禁止日常心跳事件）
public enum InstallAnalyticsEventKind: String, Codable, Equatable, Sendable {
    /// 首次安装启动时上报一次
    case appInstalled = "app_installed"
    /// 版本号发生变化（升级后首次启动）时上报一次
    case appUpgraded = "app_upgraded"
}

/// 匿名统计 UserDefaults 持久化键名集合
public enum InstallAnalyticsDefaultsKeys {
    public static let enabled = "agypulse.analytics.enabled.v1"
    public static let distinctId = "agypulse.analytics.distinctId.v1"
    public static let reportedVersion = "agypulse.analytics.reportedVersion.v1"
}

/// 本地运行环境纯技术元数据（仅包含极简匿名维度，绝不采集硬件 ID、MAC、主机名或用户名）
public struct InstallAnalyticsRuntimeContext: Equatable, Sendable {
    public let appVersion: String
    public let build: String
    public let arch: String
    public let osMajor: String
    public let locale: String

    public init(
        appVersion: String,
        build: String,
        arch: String,
        osMajor: String,
        locale: String
    ) {
        self.appVersion = AppVersionDescriptor.normalizeShortVersion(appVersion)
        self.build = build.trimmingCharacters(in: .whitespacesAndNewlines)
        self.arch = arch.trimmingCharacters(in: .whitespacesAndNewlines)
        self.osMajor = osMajor.trimmingCharacters(in: .whitespacesAndNewlines)
        self.locale = locale.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 从当前进程与宿主 Bundle 提取纯技术运行维度（可注入自定义 Bundle 便于测试）
    public static func current(bundle: Bundle = .main) -> InstallAnalyticsRuntimeContext {
        let descriptor = AppVersionDescriptor.fromBundle(bundle)
        let majorVersion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        return InstallAnalyticsRuntimeContext(
            appVersion: descriptor.shortVersion,
            build: descriptor.buildNumber,
            arch: currentProcessArchitecture(),
            osMajor: String(max(0, majorVersion)),
            locale: resolvedAnonymousLocale()
        )
    }

    /// 识别当前进程运行指令集架构（arm64 / x86_64）
    public static func currentProcessArchitecture() -> String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    /// 提取精简系统语言与地区标识（剔除自定义日历/货币等高熵扩展后缀）
    public static func resolvedAnonymousLocale(
        preferredLanguages: [String] = Locale.preferredLanguages,
        fallbackIdentifier: String = Locale.current.identifier
    ) -> String {
        let raw = preferredLanguages.first ?? fallbackIdentifier
        let baseTag = raw.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: true).first
            .map(String.init) ?? ""
        let normalized = baseTag
            .replacingOccurrences(of: "_", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? "en" : normalized
    }
}

/// 匿名统计运行配置与自动禁用开关快照
public struct InstallAnalyticsConfiguration: Equatable, Sendable {
    public static let hostInfoKey = "AgyPulseAnalyticsHost"
    public static let apiKeyInfoKey = "AgyPulsePostHogAPIKey"

    /// 编译期默认 Debug 标志（单元测试可通过显式传入 `false` 校验 Release 逻辑）
    public static var defaultIsDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    public let host: String
    public let apiKey: String
    public let isDebugBuild: Bool
    public let isUserEnabled: Bool
    public let isPreviewProcess: Bool

    public init(
        host: String,
        apiKey: String,
        isDebugBuild: Bool = InstallAnalyticsConfiguration.defaultIsDebugBuild,
        isUserEnabled: Bool = true,
        isPreviewProcess: Bool = false
    ) {
        self.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isDebugBuild = isDebugBuild
        self.isUserEnabled = isUserEnabled
        self.isPreviewProcess = isPreviewProcess
    }

    /// 从 Info.plist 读取预埋统计端点与写入型 Project API Key（缺省为空字符串时自动禁用）
    public static func fromBundle(
        _ bundle: Bundle = .main,
        isUserEnabled: Bool,
        isDebugBuild: Bool = defaultIsDebugBuild,
        isPreviewProcess: Bool = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    ) -> InstallAnalyticsConfiguration {
        let host = (bundle.object(forInfoDictionaryKey: hostInfoKey) as? String) ?? ""
        let apiKey = (bundle.object(forInfoDictionaryKey: apiKeyInfoKey) as? String) ?? ""
        return InstallAnalyticsConfiguration(
            host: host,
            apiKey: apiKey,
            isDebugBuild: isDebugBuild,
            isUserEnabled: isUserEnabled,
            isPreviewProcess: isPreviewProcess
        )
    }

    /// 当前是否满足全部发送前提（非 Debug、非 Preview、用户开启、Host 与 API Key 均有效）
    public var canReport: Bool {
        guard !isDebugBuild, !isPreviewProcess, isUserEnabled, !apiKey.isEmpty else {
            return false
        }
        return InstallAnalyticsPolicy.makeCaptureURL(host: host) != nil
    }
}

/// 档位 2 匿名统计载荷模型（仅 7 个纯技术匿名字段 + 显式禁用 IP；升级事件附加前后版本）
public struct InstallAnalyticsPayload: Equatable, Sendable {
    public let event: InstallAnalyticsEventKind
    public let distinctId: String
    public let appId: String
    public let appVersion: String
    public let build: String
    public let arch: String
    public let osMajor: String
    public let locale: String
    public let fromVersion: String?
    public let toVersion: String?

    public init(
        event: InstallAnalyticsEventKind,
        distinctId: String,
        appId: String = InstallAnalyticsPolicy.fixedAppId,
        appVersion: String,
        build: String,
        arch: String,
        osMajor: String,
        locale: String,
        fromVersion: String? = nil,
        toVersion: String? = nil
    ) {
        self.event = event
        self.distinctId = distinctId
        self.appId = appId
        self.appVersion = appVersion
        self.build = build
        self.arch = arch
        self.osMajor = osMajor
        self.locale = locale
        self.fromVersion = fromVersion
        self.toVersion = toVersion
    }

    /// 序列化为 PostHog `/capture/` 标准 JSON（显式写入 `"$ip": null`）
    public func encodedPostHogBody(apiKey: String) throws -> Data {
        let envelope = PostHogCaptureEnvelope(
            apiKey: apiKey,
            event: event.rawValue,
            distinctId: distinctId,
            properties: PostHogCaptureProperties(
                distinctId: distinctId,
                appId: appId,
                appVersion: appVersion,
                build: build,
                arch: arch,
                osMajor: osMajor,
                locale: locale,
                fromVersion: fromVersion,
                toVersion: toVersion
            )
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(envelope)
    }
}

/// 基于 UserDefaults 的轻量统计状态持久化仓库（线程安全，支持注入独立测试 Suite）
public final class InstallAnalyticsStore: @unchecked Sendable {
    private let userDefaults: UserDefaults
    private let lock = NSLock()

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    /// 用户是否开启匿名安装与版本统计（未显式设置时默认开启）
    public var isEnabled: Bool {
        lock.withLock {
            guard userDefaults.object(forKey: InstallAnalyticsDefaultsKeys.enabled) != nil else {
                return true
            }
            return userDefaults.bool(forKey: InstallAnalyticsDefaultsKeys.enabled)
        }
    }

    /// 更新并持久化统计开关状态
    public func setEnabled(_ enabled: Bool) {
        lock.withLock {
            userDefaults.set(enabled, forKey: InstallAnalyticsDefaultsKeys.enabled)
        }
    }

    /// 读取当前本地随机 UUID v4；若尚未生成则仅返回 `nil`
    public func currentDistinctId() -> String? {
        lock.withLock {
            normalizedStoredDistinctId()
        }
    }

    /// 读取或首次生成本地随机 UUID v4 匿名标识
    public func loadOrCreateDistinctId() -> String {
        lock.withLock {
            if let existing = normalizedStoredDistinctId() {
                return existing
            }
            let generated = UUID().uuidString.lowercased()
            userDefaults.set(generated, forKey: InstallAnalyticsDefaultsKeys.distinctId)
            return generated
        }
    }

    /// 一键重置匿名统计 ID：生成全新随机 UUID v4 并保留已报版本状态，避免虚增安装量
    @discardableResult
    public func resetDistinctId() -> String {
        lock.withLock {
            let regenerated = UUID().uuidString.lowercased()
            userDefaults.set(regenerated, forKey: InstallAnalyticsDefaultsKeys.distinctId)
            return regenerated
        }
    }

    /// 读取上一次已成功送达的版本号（未发送成功过返回 `nil`）
    public func loadReportedInstallVersion() -> String? {
        lock.withLock {
            guard let raw = userDefaults.string(forKey: InstallAnalyticsDefaultsKeys.reportedVersion) else {
                return nil
            }
            let normalized = AppVersionDescriptor.normalizeShortVersion(raw)
            return normalized.isEmpty ? nil : normalized
        }
    }

    /// 仅在服务端明确返回成功响应后持久化当前版本号，防止断网漏报或同版重复上报
    public func saveReportedInstallVersion(_ version: String) {
        let normalized = AppVersionDescriptor.normalizeShortVersion(version)
        guard !normalized.isEmpty else { return }
        lock.withLock {
            userDefaults.set(normalized, forKey: InstallAnalyticsDefaultsKeys.reportedVersion)
        }
    }

    private func normalizedStoredDistinctId() -> String? {
        guard let raw = userDefaults.string(forKey: InstallAnalyticsDefaultsKeys.distinctId)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              InstallAnalyticsPolicy.isValidUUIDv4(raw) else {
            return nil
        }
        return raw.lowercased()
    }
}

private struct PostHogCaptureEnvelope: Encodable {
    let apiKey: String
    let event: String
    let distinctId: String
    let properties: PostHogCaptureProperties

    enum CodingKeys: String, CodingKey {
        case apiKey = "api_key"
        case event
        case distinctId = "distinct_id"
        case properties
    }
}

private struct PostHogCaptureProperties: Encodable {
    let distinctId: String
    let appId: String
    let appVersion: String
    let build: String
    let arch: String
    let osMajor: String
    let locale: String
    let fromVersion: String?
    let toVersion: String?

    enum CodingKeys: String, CodingKey {
        case ip = "$ip"
        case distinctId = "distinct_id"
        case appId = "app_id"
        case appVersion = "app_version"
        case build
        case arch
        case osMajor = "os_major"
        case locale
        case fromVersion = "from_version"
        case toVersion = "to_version"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // 显式写入 "$ip": null，从客户端层面禁用服务端 IP 与地理位置记录
        try container.encodeNil(forKey: .ip)
        try container.encode(distinctId, forKey: .distinctId)
        try container.encode(appId, forKey: .appId)
        try container.encode(appVersion, forKey: .appVersion)
        try container.encode(build, forKey: .build)
        try container.encode(arch, forKey: .arch)
        try container.encode(osMajor, forKey: .osMajor)
        try container.encode(locale, forKey: .locale)
        if let fromVersion {
            try container.encode(fromVersion, forKey: .fromVersion)
        }
        if let toVersion {
            try container.encode(toVersion, forKey: .toVersion)
        }
    }
}
