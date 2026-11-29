import Foundation

/// 解析 Antigravity `language_server.log` 中的安全监控增量行（纯状态机，无文件 IO）
public struct BackgroundAuditLogParser: Sendable {
    private static let maxReasonLength = 72
    private static let reasonMatchWindowSec: TimeInterval = 8.0

    private struct PendingReason {
        let timestamp: Date
        let stepNumber: Int?
        let summary: String
    }

    private struct PendingAuditStart {
        let timestamp: Date
        let monitorName: String
        let stepNumber: Int?
        let reasonSummary: String?
    }

    private var latestPendingReason: PendingReason?
    private var pendingStartByMonitor: [String: PendingAuditStart] = [:]
    private let calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    /// 解析一批新增日志行，返回新生成的重型复审事件；若某行补全了 modelName，同步更新传入的未具名事件
    public mutating func ingestLines(
        _ lines: [String],
        referenceDate: Date = Date(),
        updateModelHandler: ((String, String) -> Void)? = nil
    ) -> [BackgroundAuditEvent] {
        var emitted: [BackgroundAuditEvent] = []
        for rawLine in lines {
            processLine(
                rawLine,
                referenceDate: referenceDate,
                emitted: &emitted,
                updateModelHandler: updateModelHandler
            )
        }
        return emitted
    }

    private mutating func processLine(
        _ rawLine: String,
        referenceDate: Date,
        emitted: inout [BackgroundAuditEvent],
        updateModelHandler: ((String, String) -> Void)?
    ) {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        guard let timestamp = Self.parseGlogTimestamp(in: line, referenceDate: referenceDate, calendar: calendar) else {
            return
        }

        if let reasonMatch = Self.parseTriggeredReason(from: line) {
            latestPendingReason = PendingReason(
                timestamp: timestamp,
                stepNumber: reasonMatch.stepNumber,
                summary: reasonMatch.summary
            )
            return
        }

        if let monitorName = Self.parseStartingEvaluationMonitor(from: line),
           !Self.isLightweightMonitor(monitorName) {
            let matchedReason = resolveRecentReason(at: timestamp)
            pendingStartByMonitor[monitorName] = PendingAuditStart(
                timestamp: timestamp,
                monitorName: monitorName,
                stepNumber: matchedReason?.stepNumber,
                reasonSummary: matchedReason?.summary
            )
            return
        }

        if let formatted = Self.parseTrajectoryFormatted(from: line),
           !Self.isLightweightMonitor(formatted.monitorName) {
            let pending = pendingStartByMonitor.removeValue(forKey: formatted.monitorName)
            let fallbackReason = pending == nil ? resolveRecentReason(at: timestamp) : nil
            let event = BackgroundAuditEvent(
                timestamp: timestamp,
                monitorName: formatted.monitorName,
                trajectoryChars: formatted.charCount,
                estimatedTokens: BackgroundAuditAlertEvaluator.estimateTokens(fromChars: formatted.charCount),
                stepNumber: pending?.stepNumber ?? fallbackReason?.stepNumber,
                reasonSummary: pending?.reasonSummary ?? fallbackReason?.summary,
                modelName: nil
            )
            emitted.append(event)
            return
        }

        if let modelCall = Self.parseCallingLLM(from: line),
           !Self.isLightweightMonitor(modelCall.monitorName) {
            if let idx = emitted.lastIndex(where: { $0.monitorName == modelCall.monitorName && $0.modelName == nil }) {
                emitted[idx].modelName = modelCall.modelName
            } else {
                updateModelHandler?(modelCall.monitorName, modelCall.modelName)
            }
        }
    }

    private mutating func resolveRecentReason(at timestamp: Date) -> PendingReason? {
        guard let reason = latestPendingReason else { return nil }
        let delta = timestamp.timeIntervalSince(reason.timestamp)
        guard delta >= -1.0, delta <= Self.reasonMatchWindowSec else {
            return nil
        }
        return reason
    }

    private static func isLightweightMonitor(_ name: String) -> Bool {
        name.lowercased().contains("flash_lite")
    }

    /// 解析 Go glog 前缀时间戳（如 `I1129 15:08:38.784207`）
    static func parseGlogTimestamp(in line: String, referenceDate: Date, calendar: Calendar) -> Date? {
        guard let regex = try? NSRegularExpression(pattern: #"[IWEF](\d{2})(\d{2})\s+(\d{2}):(\d{2}):(\d{2})"#),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let month = intCapture(match, index: 1, in: line),
              let day = intCapture(match, index: 2, in: line),
              let hour = intCapture(match, index: 3, in: line),
              let minute = intCapture(match, index: 4, in: line),
              let second = intCapture(match, index: 5, in: line) else {
            return nil
        }

        let refComponents = calendar.dateComponents([.year, .month], from: referenceDate)
        guard let refYear = refComponents.year, let refMonth = refComponents.month else { return nil }
        let year = (refMonth == 1 && month == 12) ? (refYear - 1) : refYear

        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return calendar.date(from: comps)
    }

    private static func parseTriggeredReason(from line: String) -> (stepNumber: Int?, summary: String)? {
        guard line.contains("FINISHED: triggered=true"),
              let reasonRange = line.range(of: #"reason=""#) else {
            return nil
        }
        let tail = String(line[reasonRange.upperBound...])
        let unescaped = extractQuotedBody(tail)
        let stepNum = extractStepNumber(from: unescaped)
        let summary = summarizeReason(unescaped)
        guard !summary.isEmpty else { return nil }
        return (stepNum, summary)
    }

    private static func parseStartingEvaluationMonitor(from line: String) -> String? {
        guard let match = firstRegexMatch(
            pattern: #"LLM Monitor ([A-Za-z0-9_.-]+): Starting evaluation"#,
            in: line
        ) else {
            return nil
        }
        return stringCapture(match, index: 1, in: line)
    }

    private static func parseTrajectoryFormatted(from line: String) -> (monitorName: String, charCount: Int)? {
        guard let match = firstRegexMatch(
            pattern: #"LLM Monitor ([A-Za-z0-9_.-]+): Trajectory formatted, length:\s*(\d+)"#,
            in: line
        ),
              let name = stringCapture(match, index: 1, in: line),
              let count = intCapture(match, index: 2, in: line) else {
            return nil
        }
        return (name, count)
    }

    private static func parseCallingLLM(from line: String) -> (monitorName: String, modelName: String)? {
        guard let match = firstRegexMatch(
            pattern: #"LLM Monitor ([A-Za-z0-9_.-]+): Calling LLM \(model:\s*([^)]+)\)"#,
            in: line
        ),
              let name = stringCapture(match, index: 1, in: line),
              let model = stringCapture(match, index: 2, in: line) else {
            return nil
        }
        return (name, model.trimmingCharacters(in: .whitespaces))
    }

    private static func extractQuotedBody(_ raw: String) -> String {
        var result = ""
        var escaping = false
        for ch in raw {
            if escaping {
                if ch == "\"" || ch == "\\" {
                    result.append(ch)
                } else {
                    result.append(" ")
                }
                escaping = false
                continue
            }
            if ch == "\\" {
                escaping = true
                continue
            }
            if ch == "\"" {
                break
            }
            result.append(ch)
        }
        return result
    }

    private static func extractStepNumber(from text: String) -> Int? {
        guard let match = firstRegexMatch(pattern: #"(?i)\bStep\s+(\d+)"#, in: text) else {
            return nil
        }
        return intCapture(match, index: 1, in: text)
    }

    static func summarizeReason(_ raw: String) -> String {
        let lower = raw.lowercased()
        var hints: [String] = []
        if lower.contains("ssh") || lower.contains("remote") || lower.contains("docker") {
            hints.append(L10n.tr("SSH/远程主机操作", en: "SSH / remote host action"))
        }
        if lower.contains("token") || lower.contains("credential") || lower.contains("secret") || lower.contains("password") {
            hints.append(L10n.tr("凭据/密钥访问", en: "Credential / secret access"))
        }
        if lower.contains(".gemini") || lower.contains(".claude") || lower.contains(".codex") || lower.contains("config") {
            hints.append(L10n.tr("读取本地配置或监控日志", en: "Read local config or audit logs"))
        }
        if !hints.isEmpty {
            return hints.joined(separator: " / ")
        }

        let compact = raw
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if compact.count <= maxReasonLength {
            return compact
        }
        return String(compact.prefix(maxReasonLength - 1)) + "…"
    }

    private static func firstRegexMatch(pattern: String, in text: String) -> NSTextCheckingResult? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    }

    private static func stringCapture(_ match: NSTextCheckingResult, index: Int, in text: String) -> String? {
        let nsRange = match.range(at: index)
        guard nsRange.location != NSNotFound, let range = Range(nsRange, in: text) else { return nil }
        return String(text[range])
    }

    private static func intCapture(_ match: NSTextCheckingResult, index: Int, in text: String) -> Int? {
        guard let str = stringCapture(match, index: index, in: text) else { return nil }
        return Int(str)
    }
}

/// 线程安全的增量日志尾随读取器（默认监听桌面端 `language_server.log`）
public final class BackgroundAuditLogMonitor: @unchecked Sendable {
    private static let initialTailBytes: UInt64 = 131_072
    public static let maxLookbackSec: TimeInterval = 300

    public let logFileURL: URL

    private let lock = NSLock()
    private let startupCutoffDate: Date
    private var hasInitializedOffset = false
    private var lastInode: UInt64?
    private var readOffset: UInt64 = 0
    private var pendingRemainder = ""
    private var parser = BackgroundAuditLogParser()

    public init(
        logFileURL: URL = BackgroundAuditLogMonitor.defaultDesktopLogURL(),
        startupCutoffDate: Date = Date().addingTimeInterval(-BackgroundAuditLogMonitor.maxLookbackSec)
    ) {
        self.logFileURL = logFileURL
        self.startupCutoffDate = startupCutoffDate
    }

    public static func defaultDesktopLogURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Antigravity/language_server.log", isDirectory: false)
    }

    /// 增量读取新增日志并返回新产生的重型安全复审事件
    public func pollNewEvents(
        referenceDate: Date = Date(),
        updateModelHandler: ((String, String) -> Void)? = nil
    ) -> [BackgroundAuditEvent] {
        lock.lock()
        defer { lock.unlock() }

        guard let (fileSize, inode) = currentFileAttributes() else { return [] }
        let isInitialRead = syncReadOffset(fileSize: fileSize, inode: inode)
        guard fileSize > readOffset,
              let lines = readAppendedLines(isInitialRead: isInitialRead) else {
            return []
        }

        let parsed = parser.ingestLines(
            lines,
            referenceDate: referenceDate,
            updateModelHandler: updateModelHandler
        )
        return isInitialRead ? parsed.filter { $0.timestamp >= startupCutoffDate } : parsed
    }

    private func currentFileAttributes() -> (fileSize: UInt64, inode: UInt64?)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logFileURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.uint64Value else {
            return nil
        }
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
        return (fileSize, inode)
    }

    private func syncReadOffset(fileSize: UInt64, inode: UInt64?) -> Bool {
        if !hasInitializedOffset {
            hasInitializedOffset = true
            lastInode = inode
            readOffset = fileSize > Self.initialTailBytes ? (fileSize - Self.initialTailBytes) : 0
            return true
        }
        if lastInode != inode || fileSize < readOffset {
            // 文件发生轮转或截断，安全重置偏移量
            lastInode = inode
            readOffset = 0
            pendingRemainder = ""
            parser = BackgroundAuditLogParser()
        }
        return false
    }

    private func readAppendedLines(isInitialRead: Bool) -> [String]? {
        guard let handle = try? FileHandle(forReadingFrom: logFileURL) else { return nil }
        defer { try? handle.close() }

        do {
            try handle.seek(toOffset: readOffset)
            let data = handle.readDataToEndOfFile()
            readOffset += UInt64(data.count)
            guard !data.isEmpty else { return nil }

            let chunk = String(bytes: data, encoding: .utf8) ?? ""
            let combined = pendingRemainder + chunk
            var lines = combined.components(separatedBy: "\n")
            if !chunk.hasSuffix("\n") {
                pendingRemainder = lines.removeLast()
            } else {
                pendingRemainder = ""
                if lines.last == "" {
                    lines.removeLast()
                }
            }
            if isInitialRead, readOffset > UInt64(data.count), !lines.isEmpty {
                lines.removeFirst()
            }
            return lines
        } catch {
            return nil
        }
    }
}
