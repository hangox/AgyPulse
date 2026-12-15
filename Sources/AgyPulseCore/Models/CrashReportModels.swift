import Foundation

/// 崩溃诊断去重持久化键名集合
public enum CrashReportDefaultsKeys {
    public static let reportedIncidentIds = "agypulse.crash.reportedIncidentIds.v1"
}

/// 单帧脱敏崩溃调用栈条目（仅含二进制短名、偏移与符号，绝不含本机路径与内存基址）
public struct CrashStackFrame: Codable, Equatable, Sendable {
    public let index: Int
    public let image: String
    public let imageOffset: Int64?
    public let symbol: String?
    public let symbolLocation: Int64?

    public init(
        index: Int,
        image: String,
        imageOffset: Int64? = nil,
        symbol: String? = nil,
        symbolLocation: Int64? = nil
    ) {
        self.index = index
        self.image = image
        self.imageOffset = imageOffset
        self.symbol = symbol
        self.symbolLocation = symbolLocation
    }

    /// 格式化单行可读调用栈摘要
    public var formattedLine: String {
        let idxPrefix = String(format: "#%02d", index)
        if let symbol, !symbol.isEmpty {
            let locSuffix = symbolLocation.map { " +\($0)" } ?? ""
            return "\(idxPrefix) \(image) \(symbol)\(locSuffix)"
        }
        if let imageOffset {
            return "\(idxPrefix) \(image) +\(imageOffset)"
        }
        return "\(idxPrefix) \(image)"
    }
}

/// 严格脱敏后的 macOS `.ips` 崩溃摘要（仅白名单技术字段，零 PII / 路径 / 对话内容）
public struct SanitizedCrashSummary: Codable, Equatable, Sendable, Identifiable {
    public let incidentId: String
    public let timestamp: String
    public let appVersion: String
    public let build: String
    public let osVersion: String
    public let arch: String
    public let exceptionType: String
    public let exceptionSignal: String
    public let terminationIndicator: String?
    public let faultingThreadIndex: Int?
    public let faultingThreadQueue: String?
    public let topAppFrame: String?
    public let frames: [CrashStackFrame]
    public let fingerprint: String
    public let sourceFileName: String

    public var id: String { incidentId }

    public init(
        incidentId: String,
        timestamp: String,
        appVersion: String,
        build: String,
        osVersion: String,
        arch: String,
        exceptionType: String,
        exceptionSignal: String,
        terminationIndicator: String?,
        faultingThreadIndex: Int?,
        faultingThreadQueue: String?,
        topAppFrame: String?,
        frames: [CrashStackFrame],
        fingerprint: String,
        sourceFileName: String
    ) {
        self.incidentId = incidentId
        self.timestamp = timestamp
        self.appVersion = appVersion
        self.build = build
        self.osVersion = osVersion
        self.arch = arch
        self.exceptionType = exceptionType
        self.exceptionSignal = exceptionSignal
        self.terminationIndicator = terminationIndicator
        self.faultingThreadIndex = faultingThreadIndex
        self.faultingThreadQueue = faultingThreadQueue
        self.topAppFrame = topAppFrame
        self.frames = frames
        self.fingerprint = fingerprint
        self.sourceFileName = sourceFileName
    }
}

/// 已上报崩溃事件 ID 去重存储（线程安全，支持测试注入独立 UserDefaults）
public final class CrashReportStore: @unchecked Sendable {
    public static let maxStoredIncidentIds = 50

    private let userDefaults: UserDefaults
    private let lock = NSLock()

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    /// 读取已上报事件 ID 列表（按记录顺序 FIFO 排列）
    public func loadReportedIncidentIds() -> [String] {
        lock.withLock {
            loadLocked()
        }
    }

    /// 判断指定 `incidentId` 是否已成功上报过
    public func hasReported(incidentId: String) -> Bool {
        let normalized = incidentId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return false }
        return lock.withLock {
            loadLocked().contains(normalized)
        }
    }

    /// 记录已成功送达的 `incidentId`（FIFO 截断至最多 50 条）
    public func markIncidentReported(_ incidentId: String) {
        let normalized = incidentId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        lock.withLock {
            var current = loadLocked()
            current.removeAll { $0 == normalized }
            current.append(normalized)
            if current.count > Self.maxStoredIncidentIds {
                current.removeFirst(current.count - Self.maxStoredIncidentIds)
            }
            userDefaults.set(current, forKey: CrashReportDefaultsKeys.reportedIncidentIds)
        }
    }

    private func loadLocked() -> [String] {
        guard let raw = userDefaults.array(forKey: CrashReportDefaultsKeys.reportedIncidentIds) as? [String] else {
            return []
        }
        return raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
