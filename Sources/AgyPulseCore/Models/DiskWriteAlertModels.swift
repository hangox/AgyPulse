import Foundation

/// Antigravity 磁盘高频写入预警级别
public enum DiskWriteAlertLevel: String, Codable, Equatable, Sendable, Comparable {
    case none
    case warning
    case critical

    private var severityRank: Int {
        switch self {
        case .none: return 0
        case .warning: return 1
        case .critical: return 2
        }
    }

    public static func < (lhs: DiskWriteAlertLevel, rhs: DiskWriteAlertLevel) -> Bool {
        lhs.severityRank < rhs.severityRank
    }
}

/// 磁盘异常写入监测阈值与防抖配置
public struct DiskWriteAlertConfig: Codable, Equatable, Sendable {
    /// 已知受影响版本（2.36.0–2.40.x）的提前预警线（MB/s）
    public static let affectedVersionWarningRateMBps: Double = 5.0
    /// 高危最小速率底线（MB/s）
    public static let minCriticalRateMBps: Double = 80.0
    /// 高危相对预警线的倍率
    public static let criticalMultiplier: Double = 4.0
    /// 单周期即刻触发高危的极端速率红线（MB/s）
    public static let instantCriticalRateMBps: Double = 200.0
    /// 触发预警所需连续超标采样次数（约 6 秒防抖）
    public static let requiredConsecutiveBreaches: Int = 2
    /// 回落至有效预警线一半以下并持续该秒数后解除告警
    public static let recoveryHoldSec: TimeInterval = 15.0
    /// 用户点击「忽略 30 分钟」后的冷却时长
    public static let snoozeDurationSec: TimeInterval = 30 * 60

    public var isEnabled: Bool
    public var warningRateMBps: Double

    public static let `default` = DiskWriteAlertConfig(
        isEnabled: true,
        warningRateMBps: 20.0
    )

    public init(isEnabled: Bool = true, warningRateMBps: Double = 20.0) {
        self.isEnabled = isEnabled
        self.warningRateMBps = warningRateMBps
    }

    /// 有效预警速率（B/s）：受影响版本自动降低至 5 MB/s 提前捕捉异常
    public func effectiveWarningRateBps(isAffectedVersion: Bool) -> Double {
        let baseMBps = isAffectedVersion
            ? min(warningRateMBps, Self.affectedVersionWarningRateMBps)
            : warningRateMBps
        return max(baseMBps, 1.0) * 1_000_000.0
    }

    /// 有效高危速率（B/s）：max(warningRateMBps * 4, 80 MB/s)
    public var effectiveCriticalRateBps: Double {
        max(warningRateMBps * Self.criticalMultiplier, Self.minCriticalRateMBps) * 1_000_000.0
    }

    /// 单周期即刻高危速率（B/s）
    public var instantCriticalRateBps: Double {
        Self.instantCriticalRateMBps * 1_000_000.0
    }
}

/// 单个 Antigravity 相关进程的磁盘写入采样与实时速率
public struct DiskWriteProcessSample: Codable, Equatable, Sendable, Identifiable {
    public let pid: Int32
    public let roleName: String
    public let executablePath: String
    public let diskWrittenBytes: UInt64
    public let logicalWrittenBytes: UInt64
    public let diskWriteRateBps: Double
    public let logicalWriteRateBps: Double

    public var id: Int32 { pid }

    public init(
        pid: Int32,
        roleName: String,
        executablePath: String,
        diskWrittenBytes: UInt64,
        logicalWrittenBytes: UInt64,
        diskWriteRateBps: Double = 0,
        logicalWriteRateBps: Double = 0
    ) {
        self.pid = pid
        self.roleName = roleName
        self.executablePath = executablePath
        self.diskWrittenBytes = diskWrittenBytes
        self.logicalWrittenBytes = logicalWrittenBytes
        self.diskWriteRateBps = diskWriteRateBps
        self.logicalWriteRateBps = logicalWriteRateBps
    }
}

/// 可疑持续膨胀的大体积任务日志信息
public struct DiskWriteLargeTaskLogInfo: Codable, Equatable, Sendable {
    public let fileName: String
    public let filePath: String
    public let sizeBytes: UInt64
    public let modifiedAt: Date

    public init(
        fileName: String,
        filePath: String,
        sizeBytes: UInt64,
        modifiedAt: Date
    ) {
        self.fileName = fileName
        self.filePath = filePath
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
    }
}

/// 宿主 Antigravity 已安装版本及待安装更新包状态
public struct DiskWriteHostVersionInfo: Codable, Equatable, Sendable {
    public static let unknown = DiskWriteHostVersionInfo(
        installedVersion: nil,
        isAffectedVersion: false,
        stagedUpdateVersion: nil,
        hasFixedUpdateReady: false
    )

    public let installedVersion: String?
    public let isAffectedVersion: Bool
    public let stagedUpdateVersion: String?
    public let hasFixedUpdateReady: Bool

    public init(
        installedVersion: String?,
        isAffectedVersion: Bool,
        stagedUpdateVersion: String?,
        hasFixedUpdateReady: Bool
    ) {
        self.installedVersion = installedVersion
        self.isAffectedVersion = isAffectedVersion
        self.stagedUpdateVersion = stagedUpdateVersion
        self.hasFixedUpdateReady = hasFixedUpdateReady
    }
}

/// 当前宿主进程组的磁盘写入监测汇总快照
public struct DiskWriteAlertSummary: Codable, Equatable, Sendable {
    public static let empty = DiskWriteAlertSummary(
        level: .none,
        currentRateBps: 0,
        logicalRateBps: 0,
        peakRateBps: 0,
        totalDiskWrittenBytes: 0,
        totalLogicalWrittenBytes: 0,
        sustainedSec: 0,
        topProcesses: [],
        hostVersion: .unknown,
        suspectLog: nil,
        isSnoozed: false,
        isPreview: false
    )

    public let level: DiskWriteAlertLevel
    public let currentRateBps: Double
    public let logicalRateBps: Double
    public let peakRateBps: Double
    public let totalDiskWrittenBytes: UInt64
    public let totalLogicalWrittenBytes: UInt64
    public let sustainedSec: TimeInterval
    public let topProcesses: [DiskWriteProcessSample]
    public let hostVersion: DiskWriteHostVersionInfo
    public let suspectLog: DiskWriteLargeTaskLogInfo?
    public let isSnoozed: Bool
    public let isPreview: Bool

    /// 仅当达到 warning/critical 且未处于 30 分钟忽略冷却时在水滴上方弹出卡片
    public var shouldShowDropletPopup: Bool {
        level >= .warning && !isSnoozed
    }

    public init(
        level: DiskWriteAlertLevel,
        currentRateBps: Double,
        logicalRateBps: Double,
        peakRateBps: Double,
        totalDiskWrittenBytes: UInt64,
        totalLogicalWrittenBytes: UInt64,
        sustainedSec: TimeInterval,
        topProcesses: [DiskWriteProcessSample],
        hostVersion: DiskWriteHostVersionInfo,
        suspectLog: DiskWriteLargeTaskLogInfo?,
        isSnoozed: Bool,
        isPreview: Bool = false
    ) {
        self.level = level
        self.currentRateBps = currentRateBps
        self.logicalRateBps = logicalRateBps
        self.peakRateBps = peakRateBps
        self.totalDiskWrittenBytes = totalDiskWrittenBytes
        self.totalLogicalWrittenBytes = totalLogicalWrittenBytes
        self.sustainedSec = sustainedSec
        self.topProcesses = topProcesses
        self.hostVersion = hostVersion
        self.suspectLog = suspectLog
        self.isSnoozed = isSnoozed
        self.isPreview = isPreview
    }
}

/// 语义化版本解析与 Antigravity App 后台写入预警策略
public enum DiskWriteVersionMatcher {
    public struct Semver: Comparable, Equatable, Sendable {
        public let major: Int
        public let minor: Int
        public let patch: Int

        public init(major: Int, minor: Int, patch: Int) {
            self.major = major
            self.minor = minor
            self.patch = patch
        }

        public static func < (lhs: Semver, rhs: Semver) -> Bool {
            if lhs.major != rhs.major { return lhs.major < rhs.major }
            if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
            return lhs.patch < rhs.patch
        }
    }

    private static let affectedLowerBound = Semver(major: 2, minor: 36, patch: 0)
    private static let earlierMitigation = Semver(major: 2, minor: 40, patch: 1)
    private static let regressionVersion = Semver(major: 2, minor: 41, patch: 0)
    private static let recommendedUpdate = Semver(major: 2, minor: 41, patch: 1)

    /// 从版本字符串中解析主次修订三段版本号（兼容前缀 `v` 与后缀 `-rc.1` / `+build`）
    public static func parseSemver(_ raw: String?) -> Semver? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let strippedPrefix = trimmed.hasPrefix("v") || trimmed.hasPrefix("V")
            ? String(trimmed.dropFirst())
            : trimmed
        let core = strippedPrefix.split(whereSeparator: { $0 == "-" || $0 == "+" }).first
            .map(String.init) ?? strippedPrefix
        let parts = core.split(separator: ".").map(String.init)
        guard parts.count >= 2,
              let major = Int(parts[0]),
              let minor = Int(parts[1]) else {
            return nil
        }
        let patch = parts.count >= 3 ? (Int(parts[2]) ?? 0) : 0
        guard major >= 0, minor >= 0, patch >= 0 else { return nil }
        return Semver(major: major, minor: minor, patch: patch)
    }

    /// 是否启用更敏感的预警阈值；其他版本继续使用实测速率兜底
    public static func isKnownAffectedVersion(_ raw: String?) -> Bool {
        guard let version = parseSemver(raw) else { return false }
        let stableEarlierMitigation = version == earlierMitigation && !isPrerelease(raw)
        return version >= affectedLowerBound && version <= regressionVersion && !stableEarlierMitigation
    }

    /// 是否是更新日志明确列出的当前推荐更新，不把未验证版本标为已修复
    public static func isFixedVersion(_ raw: String?) -> Bool {
        guard let version = parseSemver(raw) else { return false }
        return version == recommendedUpdate && !isPrerelease(raw)
    }

    private static func isPrerelease(_ raw: String?) -> Bool {
        raw?.split(separator: "+", maxSplits: 1).first?.contains("-") == true
    }
}

/// 磁盘累计写入字节与实时写入速率（十进制 SI 单位，与 macOS 活动监视器 / smartctl 口径一致）
public enum DiskWriteByteFormatter {
    public static func formatBytes(_ bytes: UInt64) -> String {
        let value = Double(bytes)
        if value >= 1_000_000_000_000 {
            return String(format: "%.2f TB", value / 1_000_000_000_000)
        }
        if value >= 1_000_000_000 {
            let gb = value / 1_000_000_000
            return gb >= 100 ? String(format: "%.0f GB", gb) : String(format: "%.2f GB", gb)
        }
        if value >= 1_000_000 {
            let mb = value / 1_000_000
            return mb >= 100 ? String(format: "%.0f MB", mb) : String(format: "%.1f MB", mb)
        }
        if value >= 1_000 {
            return String(format: "%.0f KB", value / 1_000)
        }
        return "\(bytes) B"
    }

    public static func formatRate(_ bytesPerSec: Double) -> String {
        let clamped = max(bytesPerSec, 0)
        if clamped >= 1_000_000_000 {
            return String(format: "%.2f GB/s", clamped / 1_000_000_000)
        }
        if clamped >= 1_000_000 {
            let mb = clamped / 1_000_000
            return mb >= 100 ? String(format: "%.0f MB/s", mb) : String(format: "%.1f MB/s", mb)
        }
        if clamped >= 1_000 {
            return String(format: "%.0f KB/s", clamped / 1_000)
        }
        return String(format: "%.0f B/s", clamped)
    }
}
