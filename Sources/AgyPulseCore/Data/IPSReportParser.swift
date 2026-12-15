import CryptoKit
import Foundation

/// macOS 12+ 两段式 JSON `.ips` 崩溃报告只读解析与严格白名单脱敏器
public enum IPSReportParser {
    private static let maxReportFileBytes = 5 * 1024 * 1024
    private static let maxFramesPerReport = 20

    /// 判断文件名是否为 AgyPulse 原生 `.ips` 报告（排除 `.ips.synced` 等附属文件）
    public static func isMatchingAgyPulseReportFileName(_ fileName: String) -> Bool {
        let lower = fileName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("agypulse") && lower.hasSuffix(".ips")
    }

    /// 从单份 `.ips` 数据解析并白名单脱敏出崩溃摘要；非 AgyPulse 或非 `bug_type == 309` 报告返回 `nil`
    public static func parse(data: Data, fileName: String) -> SanitizedCrashSummary? {
        guard !data.isEmpty, data.count <= maxReportFileBytes,
              let content = String(data: data, encoding: .utf8),
              let firstNewline = content.firstIndex(of: "\n") else {
            return nil
        }

        let headerText = String(content[..<firstNewline]).trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyText = String(content[content.index(after: firstNewline)...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let header = decodeDictionary(headerText),
              let body = decodeDictionary(bodyText) else {
            return nil
        }

        guard isCrashBugType(header: header, body: body),
              isAgyPulseProcess(header: header, body: body) else {
            return nil
        }

        return buildSummary(header: header, body: body, fileName: fileName)
    }

    /// 扫描指定诊断报告目录列表（支持同时传入 `DiagnosticReports` 与 `Retired`），按修改时间倒序返回去重摘要
    public static func scanDiagnosticDirectories(
        _ directories: [URL],
        maxAgeDays: Int = 14,
        maxCount: Int = 10,
        now: Date = Date()
    ) -> [SanitizedCrashSummary] {
        guard maxCount > 0, maxAgeDays >= 0 else { return [] }
        let cutoff = now.addingTimeInterval(-TimeInterval(maxAgeDays) * 86_400)
        let candidates = collectCandidateFiles(in: directories, cutoff: cutoff)
        let sorted = candidates.sorted { $0.modifiedAt > $1.modifiedAt }

        var seenIncidentIds: Set<String> = []
        var summaries: [SanitizedCrashSummary] = []
        summaries.reserveCapacity(min(maxCount, sorted.count))

        for item in sorted {
            guard summaries.count < maxCount,
                  let data = try? Data(contentsOf: item.url, options: [.mappedIfSafe]),
                  let summary = parse(data: data, fileName: item.url.lastPathComponent),
                  seenIncidentIds.insert(summary.incidentId).inserted else {
                continue
            }
            summaries.append(summary)
        }
        return summaries
    }
}

private extension IPSReportParser {
    struct CandidateReportFile {
        let url: URL
        let modifiedAt: Date
    }

    static func collectCandidateFiles(in directories: [URL], cutoff: Date) -> [CandidateReportFile] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var collected: [CandidateReportFile] = []

        for dir in directories {
            guard let urls = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for url in urls where isMatchingAgyPulseReportFileName(url.lastPathComponent) {
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true,
                      let size = values.fileSize, size > 0, size <= maxReportFileBytes else {
                    continue
                }
                let modifiedAt = values.contentModificationDate ?? .distantPast
                guard modifiedAt >= cutoff else {
                    continue
                }
                collected.append(CandidateReportFile(url: url, modifiedAt: modifiedAt))
            }
        }
        return collected
    }

    static func decodeDictionary(_ rawJSON: String) -> [String: Any]? {
        guard let data = rawJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }

    static func isCrashBugType(header: [String: Any], body: [String: Any]) -> Bool {
        let headerType = stringValue(header["bug_type"])
        let bodyType = stringValue(body["bug_type"])
        return headerType == "309" || bodyType == "309"
    }

    static func isAgyPulseProcess(header: [String: Any], body: [String: Any]) -> Bool {
        let candidates = [
            stringValue(header["app_name"]),
            stringValue(header["name"]),
            stringValue(body["procName"]),
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return candidates.contains("agypulse")
    }

    static func buildSummary(
        header: [String: Any],
        body: [String: Any],
        fileName: String
    ) -> SanitizedCrashSummary {
        let timestamp = sanitize(
            stringValue(header["timestamp"]) ?? stringValue(body["captureTime"]) ?? ""
        )
        let appVersion = sanitize(stringValue(header["app_version"]) ?? "")
        let build = sanitize(stringValue(header["build_version"]) ?? "")
        let osVersion = resolveOSVersion(header: header, body: body)
        let arch = normalizeArchitecture(stringValue(body["cpuType"]))

        let exceptionDict = body["exception"] as? [String: Any] ?? [:]
        let terminationDict = body["termination"] as? [String: Any] ?? [:]
        let exceptionType = sanitize(stringValue(exceptionDict["type"]) ?? "UNKNOWN")
        let exceptionSignal = sanitize(stringValue(exceptionDict["signal"]) ?? "UNKNOWN")
        let terminationIndicator = stringValue(terminationDict["indicator"]).map(sanitize)
            .flatMap { $0.isEmpty ? nil : $0 }

        let faultingThreadIndex = intValue(body["faultingThread"])
        let extractedThread = extractFaultingThread(body: body, faultingThreadIndex: faultingThreadIndex)
        let topAppFrame = resolveTopAppFrame(from: extractedThread.frames)
        let fingerprint = computeFingerprint(
            exceptionType: exceptionType,
            exceptionSignal: exceptionSignal,
            topAppFrame: topAppFrame,
            frames: extractedThread.frames
        )
        let incidentId = resolveIncidentId(
            header: header,
            body: body,
            fileName: fileName,
            timestamp: timestamp
        )

        return SanitizedCrashSummary(
            incidentId: incidentId,
            timestamp: timestamp,
            appVersion: appVersion,
            build: build,
            osVersion: osVersion,
            arch: arch,
            exceptionType: exceptionType,
            exceptionSignal: exceptionSignal,
            terminationIndicator: terminationIndicator,
            faultingThreadIndex: faultingThreadIndex,
            faultingThreadQueue: extractedThread.queue,
            topAppFrame: topAppFrame,
            frames: extractedThread.frames,
            fingerprint: fingerprint,
            sourceFileName: fileName
        )
    }

    static func resolveOSVersion(header: [String: Any], body: [String: Any]) -> String {
        if let rawHeader = stringValue(header["os_version"]), !rawHeader.isEmpty {
            return sanitize(rawHeader)
        }
        if let osDict = body["osVersion"] as? [String: Any] {
            let train = stringValue(osDict["train"]) ?? ""
            let build = stringValue(osDict["build"]) ?? ""
            let combined = [train, build.isEmpty ? "" : "(\(build))"]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !combined.isEmpty {
                return sanitize(combined)
            }
        }
        return "macOS"
    }

    static func normalizeArchitecture(_ raw: String?) -> String {
        let lower = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("arm-64") || lower.contains("arm64") {
            return "arm64"
        }
        if lower.contains("x86-64") || lower.contains("x86_64") {
            return "x86_64"
        }
        return lower.isEmpty ? "unknown" : lower
    }

    static func extractFaultingThread(
        body: [String: Any],
        faultingThreadIndex: Int?
    ) -> (queue: String?, frames: [CrashStackFrame]) {
        guard let threads = body["threads"] as? [[String: Any]],
              let ftIndex = faultingThreadIndex,
              threads.indices.contains(ftIndex) else {
            return (nil, [])
        }
        let thread = threads[ftIndex]
        let queue = stringValue(thread["queue"]).map(sanitize).flatMap { $0.isEmpty ? nil : $0 }
        let usedImages = body["usedImages"] as? [[String: Any]] ?? []
        let rawFrames = thread["frames"] as? [[String: Any]] ?? []

        var parsedFrames: [CrashStackFrame] = []
        let limit = min(maxFramesPerReport, rawFrames.count)
        parsedFrames.reserveCapacity(limit)

        for index in 0 ..< limit {
            let frame = rawFrames[index]
            let imageIndex = intValue(frame["imageIndex"]) ?? -1
            let imageName = resolveImageShortName(at: imageIndex, in: usedImages)
            let offset = int64Value(frame["imageOffset"])
            let symbol = stringValue(frame["symbol"]).map(sanitize).flatMap { $0.isEmpty ? nil : $0 }
            let symbolLoc = int64Value(frame["symbolLocation"])
            parsedFrames.append(
                CrashStackFrame(
                    index: index,
                    image: imageName,
                    imageOffset: offset,
                    symbol: symbol,
                    symbolLocation: symbolLoc
                )
            )
        }
        return (queue, parsedFrames)
    }

    static func resolveImageShortName(at imageIndex: Int, in usedImages: [[String: Any]]) -> String {
        guard usedImages.indices.contains(imageIndex) else {
            return "unknown"
        }
        let image = usedImages[imageIndex]
        if let name = stringValue(image["name"])?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return sanitize(name)
        }
        if let path = stringValue(image["path"])?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
            return sanitize(URL(fileURLWithPath: path).lastPathComponent)
        }
        return "unknown"
    }

    static func resolveTopAppFrame(from frames: [CrashStackFrame]) -> String? {
        guard let frame = frames.first(where: { $0.image.lowercased() == "agypulse" }) else {
            return nil
        }
        if let symbol = frame.symbol, !symbol.isEmpty {
            return sanitize(symbol)
        }
        if let offset = frame.imageOffset {
            return "AgyPulse +\(offset)"
        }
        return "AgyPulse"
    }

    static func computeFingerprint(
        exceptionType: String,
        exceptionSignal: String,
        topAppFrame: String?,
        frames: [CrashStackFrame]
    ) -> String {
        let anchor: String
        if let topAppFrame, !topAppFrame.isEmpty {
            anchor = topAppFrame
        } else {
            anchor = frames.prefix(3)
                .map { frame in
                    if let symbol = frame.symbol, !symbol.isEmpty {
                        return "\(frame.image):\(symbol)"
                    }
                    return "\(frame.image):+\(frame.imageOffset ?? 0)"
                }
                .joined(separator: ">")
        }
        let material = "\(exceptionType)|\(exceptionSignal)|\(anchor)"
        return sha256Prefix16(material)
    }

    static func resolveIncidentId(
        header: [String: Any],
        body: [String: Any],
        fileName: String,
        timestamp: String
    ) -> String {
        if let id = stringValue(header["incident_id"])?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return id
        }
        if let id = stringValue(body["incident"])?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return id
        }
        return sha256Prefix16("\(fileName)|\(timestamp)")
    }

    static func sha256Prefix16(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func sanitize(_ raw: String) -> String {
        QuotaDiagnosticReportBuilder.sanitizeSensitiveText(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func stringValue(_ any: Any?) -> String? {
        if let str = any as? String { return str }
        if let num = any as? NSNumber { return num.stringValue }
        return nil
    }

    static func intValue(_ any: Any?) -> Int? {
        if let intVal = any as? Int { return intVal }
        if let num = any as? NSNumber { return num.intValue }
        return nil
    }

    static func int64Value(_ any: Any?) -> Int64? {
        if let val = any as? Int64 { return val }
        if let val = any as? Int { return Int64(val) }
        if let num = any as? NSNumber { return num.int64Value }
        return nil
    }
}
