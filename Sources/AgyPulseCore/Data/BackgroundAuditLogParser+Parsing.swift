import Foundation

// MARK: - 日志正则与文本清洗辅助

extension BackgroundAuditLogParser {
    private static let glogTimestampRegex = try? NSRegularExpression(
        pattern: #"[IWEF](\d{2})(\d{2})\s+(\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?"#
    )
    private static let goroutineRegex = try? NSRegularExpression(
        pattern: #"[IWEF]\d{4}\s+\d{2}:\d{2}:\d{2}(?:\.\d+)?\s+(\d+)\s+"#
    )
    private static let startEvalRegex = try? NSRegularExpression(
        pattern: #"LLM Monitor ([A-Za-z0-9_.-]+): Starting evaluation"#
    )
    private static let trajectoryRegex = try? NSRegularExpression(
        pattern: #"LLM Monitor ([A-Za-z0-9_.-]+): Trajectory formatted, length:\s*(\d+)"#
    )
    private static let callingLLMRegex = try? NSRegularExpression(
        pattern: #"LLM Monitor ([A-Za-z0-9_.-]+): Calling LLM \(model:\s*([^)]+)\)"#
    )
    private static let parentFailedRegex = try? NSRegularExpression(
        pattern: #"Monitor ([A-Za-z0-9_.-]+): parent ([A-Za-z0-9_.-]+) failed, running it anyway"#
    )
    private static let finishedRegex = try? NSRegularExpression(
        pattern: #"Monitor ([A-Za-z0-9_.-]+) FINISHED:\s*triggered=(true|false)"#
    )
    private static let durationRegex = try? NSRegularExpression(
        pattern: #"duration=([0-9.]+)(ns|µs|us|ms|s)\b"#
    )
    private static let stepPrefixRegex = try? NSRegularExpression(
        pattern: #"(?i)^In\s+Step\s+\d+,\s*"#
    )
    private static let stepNumberRegex = try? NSRegularExpression(
        pattern: #"(?i)\bStep\s+(\d+)"#
    )

    /// 解析 Go glog 前缀时间戳（含微秒小数部分，如 `I1129 15:08:38.784207`）
    static func parseGlogTimestamp(in line: String, referenceDate: Date, calendar: Calendar) -> Date? {
        guard let regex = glogTimestampRegex,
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
        guard let baseDate = calendar.date(from: comps) else { return nil }

        if let fracStr = stringCapture(match, index: 6, in: line),
           !fracStr.isEmpty,
           let fracNum = Double("0.\(fracStr)") {
            return baseDate.addingTimeInterval(fracNum)
        }
        return baseDate
    }

    static func parseGoroutineId(in line: String) -> String? {
        guard let regex = goroutineRegex,
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else {
            return nil
        }
        return stringCapture(match, index: 1, in: line)
    }

    static func parseParentFailedLine(from line: String) -> (monitorName: String, parentMonitor: String)? {
        guard let regex = parentFailedRegex,
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let monitor = stringCapture(match, index: 1, in: line),
              let parent = stringCapture(match, index: 2, in: line) else {
            return nil
        }
        return (monitor, parent)
    }

    static func parseMonitorFinished(from line: String) -> MonitorFinishedMatch? {
        guard let regex = finishedRegex,
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let monitor = stringCapture(match, index: 1, in: line),
              let trigStr = stringCapture(match, index: 2, in: line) else {
            return nil
        }
        let rawReason: String
        if let reasonRange = line.range(of: #"reason=""#) {
            rawReason = extractQuotedBody(String(line[reasonRange.upperBound...]))
        } else {
            rawReason = ""
        }
        return MonitorFinishedMatch(
            monitorName: monitor,
            triggered: trigStr == "true",
            rawReason: rawReason,
            durationSec: parseDurationSeconds(from: line)
        )
    }

    static func parseDurationSeconds(from line: String) -> Double? {
        guard let regex = durationRegex,
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let numStr = stringCapture(match, index: 1, in: line),
              let unit = stringCapture(match, index: 2, in: line),
              let value = Double(numStr) else {
            return nil
        }
        switch unit {
        case "s": return value
        case "ms": return value / 1_000.0
        case "µs", "us": return value / 1_000_000.0
        case "ns": return value / 1_000_000_000.0
        default: return nil
        }
    }

    static func parseStartingEvaluationMonitor(from line: String) -> String? {
        guard let regex = startEvalRegex,
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else {
            return nil
        }
        return stringCapture(match, index: 1, in: line)
    }

    static func parseTrajectoryFormatted(from line: String) -> (monitorName: String, charCount: Int)? {
        guard let regex = trajectoryRegex,
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let name = stringCapture(match, index: 1, in: line),
              let count = intCapture(match, index: 2, in: line) else {
            return nil
        }
        return (name, count)
    }

    static func parseCallingLLM(from line: String) -> (monitorName: String, modelName: String)? {
        guard let regex = callingLLMRegex,
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let name = stringCapture(match, index: 1, in: line),
              let model = stringCapture(match, index: 2, in: line) else {
            return nil
        }
        return (name, model.trimmingCharacters(in: .whitespaces))
    }

    static func extractQuotedBody(_ raw: String) -> String {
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

    static func extractStepNumber(from text: String) -> Int? {
        guard let regex = stepNumberRegex,
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        return intCapture(match, index: 1, in: text)
    }

    /// 直接清洗并保留真实日志触发原因，不做易误伤的关键词强行归类
    static func cleanReasonText(_ raw: String) -> String {
        var compact = raw
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let regex = stepPrefixRegex {
            let range = NSRange(compact.startIndex..., in: compact)
            compact = regex.stringByReplacingMatches(in: compact, range: range, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if compact.count <= maxReasonLength {
            return compact
        }
        return String(compact.prefix(maxReasonLength - 1)) + "…"
    }

    static func stringCapture(_ match: NSTextCheckingResult, index: Int, in text: String) -> String? {
        let nsRange = match.range(at: index)
        guard nsRange.location != NSNotFound, let range = Range(nsRange, in: text) else { return nil }
        return String(text[range])
    }

    static func intCapture(_ match: NSTextCheckingResult, index: Int, in text: String) -> Int? {
        guard let str = stringCapture(match, index: index, in: text) else { return nil }
        return Int(str)
    }
}
