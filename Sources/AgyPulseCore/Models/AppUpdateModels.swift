import Foundation

/// 应用当前或候选版本的结构化描述（兼容语义化版本与单调整数构建号）
public struct AppVersionDescriptor: Equatable, Hashable, Sendable {
    public let shortVersion: String
    public let buildNumber: String

    public init(shortVersion: String, buildNumber: String) {
        self.shortVersion = Self.normalizeShortVersion(shortVersion)
        self.buildNumber = buildNumber.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 紧凑版本文案（如 `v0.1.0`）
    public var compactDisplayText: String {
        "v\(shortVersion)"
    }

    /// 完整版本文案（如 `v0.1.0 (1)`；无构建号时退化为 `v0.1.0`）
    public var fullDisplayText: String {
        guard !buildNumber.isEmpty else {
            return compactDisplayText
        }
        return "\(compactDisplayText) (\(buildNumber))"
    }

    /// 从指定 Bundle 读取单一真源版本信息；脱离 .app（如 `swift test`）时安全回退
    public static func fromBundle(
        _ bundle: Bundle = .main,
        fallbackShortVersion: String = AgyPulseCoreInfo.fallbackVersion,
        fallbackBuildNumber: String = AgyPulseCoreInfo.fallbackBuildNumber
    ) -> AppVersionDescriptor {
        let rawShort = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawBuild = (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let shortVersion = (rawShort?.isEmpty == false ? rawShort! : fallbackShortVersion)
        let buildNumber = (rawBuild?.isEmpty == false ? rawBuild! : fallbackBuildNumber)
        return AppVersionDescriptor(shortVersion: shortVersion, buildNumber: buildNumber)
    }

    /// 按 Sparkle 规则判断候选版本是否高于当前版本（优先比较 CFBundleVersion，相等时再比较语义化版本）
    public static func isNewer(
        candidateBuild: String,
        candidateShortVersion: String?,
        than current: AppVersionDescriptor
    ) -> Bool {
        let buildComparison = compareDotSeparatedVersion(candidateBuild, current.buildNumber)
        if buildComparison != .orderedSame {
            return buildComparison == .orderedDescending
        }
        guard let candidateShortVersion, !candidateShortVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        let normalizedCandidate = normalizeShortVersion(candidateShortVersion)
        return compareDotSeparatedVersion(normalizedCandidate, current.shortVersion) == .orderedDescending
    }

    /// 规范化去掉可选前导 `v` / `V` 与空白
    public static func normalizeShortVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    /// 逐段比较点分数字版本号（支持 `0.1.10 > 0.1.2` 与 `12 > 2`）
    public static func compareDotSeparatedVersion(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let leftParts = parseNumericSegments(lhs)
        let rightParts = parseNumericSegments(rhs)
        let maxCount = max(leftParts.count, rightParts.count)
        for index in 0..<maxCount {
            let leftValue = index < leftParts.count ? leftParts[index] : 0
            let rightValue = index < rightParts.count ? rightParts[index] : 0
            if leftValue < rightValue {
                return .orderedAscending
            }
            if leftValue > rightValue {
                return .orderedDescending
            }
        }
        return .orderedSame
    }

    private static func parseNumericSegments(_ raw: String) -> [Int] {
        let cleaned = normalizeShortVersion(raw)
            .split(separator: "-", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? ""
        return cleaned
            .split(separator: ".")
            .map { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
    }
}

/// 发现到的可用新版本摘要信息
public struct AvailableUpdateInfo: Equatable, Hashable, Sendable {
    public let shortVersion: String
    public let buildNumber: String
    public let releaseNotesSummary: String?
    public let publishedAt: Date?

    public init(
        shortVersion: String,
        buildNumber: String,
        releaseNotesSummary: String? = nil,
        publishedAt: Date? = nil
    ) {
        self.shortVersion = AppVersionDescriptor.normalizeShortVersion(shortVersion)
        self.buildNumber = buildNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNotes = releaseNotesSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.releaseNotesSummary = (trimmedNotes?.isEmpty == false) ? trimmedNotes : nil
        self.publishedAt = publishedAt
    }

    /// 用于横幅与按钮的展示版本号（优先短版本，如 `v0.2.0`）
    public var displayVersion: String {
        if !shortVersion.isEmpty {
            return "v\(shortVersion)"
        }
        return buildNumber.isEmpty ? L10n.tr("新版本", en: "New Version") : "Build \(buildNumber)"
    }
}

/// 客户端软件更新实时状态（驱动设置页「软件更新」与顶部菜单栏控台提醒）
public enum AppUpdateStatus: Equatable, Sendable {
    case idle
    case unavailableInDevMode(reason: String)
    case checking
    case upToDate(checkedAt: Date)
    case updateAvailable(AvailableUpdateInfo)
    case downloading(AvailableUpdateInfo)
    case readyToInstall(AvailableUpdateInfo)
    case failed(message: String)

    /// 当前待处理的新版本信息（含发现、下载中与已就绪安装三态）
    public var availableUpdate: AvailableUpdateInfo? {
        switch self {
        case .updateAvailable(let info), .downloading(let info), .readyToInstall(let info):
            return info
        default:
            return nil
        }
    }

    /// 是否存在尚未安装的新版本提醒
    public var hasPendingUpdate: Bool {
        availableUpdate != nil
    }

    /// 当前是否正在进行检查或下载
    public var isBusy: Bool {
        switch self {
        case .checking, .downloading:
            return true
        default:
            return false
        }
    }

    /// 面向菜单栏横幅或状态胶囊的简洁提示
    public var bannerTitle: String? {
        switch self {
        case .updateAvailable(let info):
            return L10n.tr("发现新版本 \(info.displayVersion)", en: "Update available: \(info.displayVersion)")
        case .downloading(let info):
            return L10n.tr("正在下载 \(info.displayVersion)…", en: "Downloading \(info.displayVersion)…")
        case .readyToInstall(let info):
            return L10n.tr("\(info.displayVersion) 已就绪，可重启更新", en: "\(info.displayVersion) ready to install")
        default:
            return nil
        }
    }

    /// 面向菜单栏横幅右侧的动作文案
    public var bannerActionTitle: String {
        switch self {
        case .readyToInstall:
            return L10n.tr("重启更新", en: "Restart & Update")
        case .downloading:
            return L10n.tr("查看进度", en: "View Progress")
        default:
            return L10n.tr("立即更新", en: "Update Now")
        }
    }
}

/// 当前运行环境快照（用于纯逻辑校验是否允许启动 Sparkle 自动更新）
public struct AppUpdateEnvironment: Equatable, Sendable {
    public let bundleURL: URL
    public let bundleIdentifier: String?
    public let feedURLString: String?
    public let publicEDKey: String?
    public let isPreviewProcess: Bool
    public let isOnboardingCompleted: Bool

    public init(
        bundleURL: URL,
        bundleIdentifier: String?,
        feedURLString: String?,
        publicEDKey: String?,
        isPreviewProcess: Bool = false,
        isOnboardingCompleted: Bool = true
    ) {
        self.bundleURL = bundleURL
        self.bundleIdentifier = bundleIdentifier
        self.feedURLString = feedURLString
        self.publicEDKey = publicEDKey
        self.isPreviewProcess = isPreviewProcess
        self.isOnboardingCompleted = isOnboardingCompleted
    }
}

/// 更新能力评估结果
public enum AppUpdateCapability: Equatable, Sendable {
    case enabled(feedURL: URL)
    case unavailable(reason: String)

    public var isEnabled: Bool {
        if case .enabled = self {
            return true
        }
        return false
    }
}

/// 自动更新环境守卫、时间格式化与检查策略纯函数引擎（100% 脱离 AppKit 可单测）
public enum AppUpdatePolicyEvaluator {
    /// 默认自动检查周期：24 小时
    public static let defaultCheckIntervalSeconds: TimeInterval = 86_400
    /// 应用冷启动后延迟首次后台静默检查的秒数（避免与窗口挂载争抢资源）
    public static let startupCheckDelaySeconds: TimeInterval = 20
    /// Ed25519 公钥解码后的固定字节数
    public static let ed25519PublicKeyByteLength = 32

    /// 校验当前运行环境是否满足启用 Sparkle 自动更新的前置条件
    public static func evaluateCapability(environment: AppUpdateEnvironment) -> AppUpdateCapability {
        if environment.isPreviewProcess {
            return .unavailable(reason: L10n.tr("预览模式下已停用自动更新", en: "Automatic updates are disabled in preview mode"))
        }
        guard LaunchAtLoginEvaluator.isValidAppBundle(
            bundleURL: environment.bundleURL,
            bundleIdentifier: environment.bundleIdentifier
        ) else {
            return .unavailable(
                reason: L10n.tr("需通过打包后的 AgyPulse.app 运行方可检查更新", en: "Run from the packaged AgyPulse.app to check for updates")
            )
        }
        guard let feedURL = validatedFeedURL(environment.feedURLString) else {
            return .unavailable(reason: L10n.tr("未配置有效的 HTTPS 更新源地址", en: "No valid HTTPS update feed URL configured"))
        }
        guard isValidEd25519PublicKey(environment.publicEDKey) else {
            return .unavailable(reason: L10n.tr("未配置有效的 EdDSA 更新验签公钥", en: "No valid EdDSA public key configured"))
        }
        return .enabled(feedURL: feedURL)
    }

    /// 判定当前是否应当触发启动后的静默自动检查（首次引导未完成前保持静默，避免弹窗冲突）
    public static func shouldScheduleAutomaticCheck(
        environment: AppUpdateEnvironment,
        automaticallyChecksEnabled: Bool
    ) -> Bool {
        guard automaticallyChecksEnabled, environment.isOnboardingCompleted else {
            return false
        }
        return evaluateCapability(environment: environment).isEnabled
    }

    /// 校验更新源 URL：生产要求 HTTPS，本地端到端回归测试放行 `127.0.0.1` / `localhost`
    public static func validatedFeedURL(_ rawString: String?) -> URL? {
        guard let trimmed = rawString?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        if scheme == "https" {
            return url
        }
        if scheme == "http", host == "127.0.0.1" || host == "localhost" {
            return url
        }
        return nil
    }

    /// 校验 Base64 编码的 Ed25519 公钥是否为合法 32 字节
    public static func isValidEd25519PublicKey(_ rawKey: String?) -> Bool {
        guard let trimmed = rawKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let decoded = Data(base64Encoded: trimmed) else {
            return false
        }
        return decoded.count == ed25519PublicKeyByteLength
    }

    /// 格式化设置页中「上次检查时间」的自然语言文案
    public static func formatLastCheckedDescription(lastCheckedAt: Date?, now: Date = Date()) -> String {
        guard let lastCheckedAt else {
            return L10n.tr("尚未检查更新", en: "Never checked")
        }
        let elapsed = max(0, now.timeIntervalSince(lastCheckedAt))
        if elapsed < 60 {
            return L10n.tr("刚刚已检查", en: "Checked just now")
        }
        if elapsed < 3_600 {
            let minutes = Int(elapsed / 60)
            return L10n.tr("\(minutes) 分钟前检查", en: minutes == 1 ? "Checked 1 min ago" : "Checked \(minutes) mins ago")
        }
        if elapsed < 86_400 {
            let hours = Int(elapsed / 3_600)
            return L10n.tr("\(hours) 小时前检查", en: hours == 1 ? "Checked 1 hr ago" : "Checked \(hours) hrs ago")
        }
        let days = Int(elapsed / 86_400)
        return L10n.tr("\(days) 天前检查", en: days == 1 ? "Checked 1 day ago" : "Checked \(days) days ago")
    }
}
