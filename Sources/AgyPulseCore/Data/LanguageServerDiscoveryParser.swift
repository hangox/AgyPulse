import Foundation

/// daemon/*.json 解析出的新版 Antigravity Language Server 发现条目
public struct LanguageServerDaemonDiscovery: Equatable, Sendable {
    public var pid: Int
    public var httpPort: Int
    public var httpsPort: Int?
    public var csrfToken: String
    public var lsVersion: String?
    public var fileModifiedTimeSec: Double

    public init(
        pid: Int,
        httpPort: Int,
        httpsPort: Int? = nil,
        csrfToken: String,
        lsVersion: String? = nil,
        fileModifiedTimeSec: Double = 0
    ) {
        self.pid = pid
        self.httpPort = httpPort
        self.httpsPort = httpsPort
        self.csrfToken = csrfToken
        self.lsVersion = lsVersion
        self.fileModifiedTimeSec = fileModifiedTimeSec
    }
}

/// Language Server 进程参数、daemon/*.json 发现文件、监听端口与配额 JSON 静态解析工具
enum LanguageServerDiscoveryParser {
    /// 解析 daemon/*.json 单个文件内容（校验有效 httpPort 与非空 csrfToken）
    static func parseDaemonDiscoveryJSON(
        _ data: Data,
        fileModifiedTimeSec: Double = 0
    ) -> LanguageServerDaemonDiscovery? {
        guard let decoded = try? JSONDecoder().decode(DaemonDiscoveryFileDTO.self, from: data),
              let port = decoded.httpPort,
              (1 ... 65535).contains(port),
              let token = decoded.csrfToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            return nil
        }
        return LanguageServerDaemonDiscovery(
            pid: decoded.pid ?? 0,
            httpPort: port,
            httpsPort: decoded.httpsPort,
            csrfToken: token,
            lsVersion: decoded.lsVersion,
            fileModifiedTimeSec: fileModifiedTimeSec
        )
    }

    /// 扫描 daemon 目录加载所有发现文件，过滤已退出僵尸 PID 并按时间/PID 降序排列
    static func loadDaemonDiscoveries(
        in directory: URL,
        isProcessAlive: (Int) -> Bool
    ) -> [LanguageServerDaemonDiscovery] {
        guard let fileNames = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return []
        }
        var parsedItems: [LanguageServerDaemonDiscovery] = []
        for fileName in fileNames where fileName.hasSuffix(".json") {
            let fileURL = directory.appendingPathComponent(fileName)
            guard let data = try? Data(contentsOf: fileURL) else { continue }
            let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
            let mtimeSec = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            if let entry = parseDaemonDiscoveryJSON(data, fileModifiedTimeSec: mtimeSec) {
                parsedItems.append(entry)
            }
        }
        return sortDaemonDiscoveries(parsedItems, isProcessAlive: isProcessAlive)
    }

    /// 过滤失效僵尸 PID 并按文件修改时间降序、同时间按 PID 降序排列候选发现记录
    static func sortDaemonDiscoveries(
        _ items: [LanguageServerDaemonDiscovery],
        isProcessAlive: (Int) -> Bool
    ) -> [LanguageServerDaemonDiscovery] {
        let aliveItems = items.filter { item in
            item.pid <= 0 || isProcessAlive(item.pid)
        }
        return aliveItems.sorted { lhs, rhs in
            if abs(lhs.fileModifiedTimeSec - rhs.fileModifiedTimeSec) > 0.000_5 {
                return lhs.fileModifiedTimeSec > rhs.fileModifiedTimeSec
            }
            return lhs.pid > rhs.pid
        }
    }
    /// 从 `/bin/ps -eo pid,args` 输出中提取候选进程，优先排列 Antigravity 主进程
    static func parseCandidates(fromPsOutput output: String) -> [LanguageServerProcessCandidate] {
        var candidates: [LanguageServerProcessCandidate] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty,
                  let splitIdx = trimmed.firstIndex(where: \.isWhitespace) else {
                continue
            }
            guard let pid = Int(trimmed[..<splitIdx]), pid > 0 else { continue }
            let argsPart = trimmed[splitIdx...].trimmingCharacters(in: .whitespaces)
            guard isGenuineLanguageServerCommand(argsPart),
                  let csrfToken = extractFlagValue(named: "--csrf_token", in: argsPart) else {
                continue
            }

            let isPreferred = argsPart.contains("--override_ide_name antigravity")
                || argsPart.contains("--override_ide_name=antigravity")
                || argsPart.contains("--app_data_dir antigravity")
                || argsPart.contains("--app_data_dir=antigravity")
            candidates.append(
                LanguageServerProcessCandidate(
                    pid: pid,
                    csrfToken: csrfToken,
                    isAntigravityPreferred: isPreferred
                )
            )
        }

        candidates.sort { lhs, rhs in
            if lhs.isAntigravityPreferred != rhs.isAntigravityPreferred {
                return lhs.isAntigravityPreferred && !rhs.isAntigravityPreferred
            }
            return lhs.pid > rhs.pid
        }
        return candidates
    }

    /// 从 `/usr/sbin/lsof` 输出提取去重后的 TCP LISTEN 端口列表
    static func parseListeningPorts(fromLsofOutput output: String) -> [Int] {
        let pattern = #"(?:127\.0\.0\.1|localhost|\*):(\d+)\s*\(LISTEN\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let matches = regex.matches(
            in: output,
            range: NSRange(output.startIndex..., in: output)
        )

        var seen = Set<Int>()
        var ports: [Int] = []
        for match in matches {
            guard let portRange = Range(match.range(at: 1), in: output),
                  let port = Int(output[portRange]),
                  (1 ... 65535).contains(port) else {
                continue
            }
            if seen.insert(port).inserted {
                ports.append(port)
            }
        }
        return ports
    }

    /// 解析 RetrieveUserQuotaSummary JSON 响应为 QuotaBucket 数组
    static func parseQuotaBuckets(from jsonData: Data) throws -> [QuotaBucket] {
        let decoded = try JSONDecoder().decode(QuotaSummaryEnvelope.self, from: jsonData)
        let groups = decoded.response?.groups ?? []
        var result: [QuotaBucket] = []
        for group in groups {
            let groupName = group.displayName ?? ""
            for bucket in group.buckets ?? [] {
                let fraction = bucket.remainingFraction ?? 0
                let pct = ProtobufWireDecoder.roundTo1(fraction * 100.0)
                let exactPct = ProtobufWireDecoder.roundTo2(fraction * 100.0)
                result.append(
                    QuotaBucket(
                        id: bucket.bucketId ?? "",
                        group: groupName,
                        window: bucket.window ?? "",
                        remainingPct: pct,
                        exactRemainingPct: exactPct,
                        resetTime: bucket.resetTime
                    )
                )
            }
        }
        return result
    }

    private static func isGenuineLanguageServerCommand(_ argsPart: String) -> Bool {
        guard argsPart.contains("language_server"), argsPart.contains("--csrf_token") else {
            return false
        }
        let prefixBeforeFlags: Substring
        if let flagRange = argsPart.range(of: " --") {
            prefixBeforeFlags = argsPart[..<flagRange.lowerBound]
        } else {
            prefixBeforeFlags = argsPart[...]
        }
        let exePath = prefixBeforeFlags.trimmingCharacters(in: .whitespaces)
        guard !exePath.contains(" -c ") else { return false }
        return exePath == "language_server" || exePath.hasSuffix("/language_server")
    }

    private static func extractFlagValue(named flag: String, in commandLine: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: flag)
        let pattern = escaped + #"(?:=|\s+)([^\s"']+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                  in: commandLine,
                  range: NSRange(commandLine.startIndex..., in: commandLine)
              ),
              let valRange = Range(match.range(at: 1), in: commandLine) else {
            return nil
        }
        let token = String(commandLine[valRange])
        return token.isEmpty ? nil : token
    }
}

private struct DaemonDiscoveryFileDTO: Decodable {
    let pid: Int?
    let httpPort: Int?
    let httpsPort: Int?
    let csrfToken: String?
    let lsVersion: String?
}

private struct QuotaSummaryEnvelope: Decodable {
    let response: QuotaResponseBody?
}

private struct QuotaResponseBody: Decodable {
    let groups: [QuotaGroupItem]?
}

private struct QuotaGroupItem: Decodable {
    let displayName: String?
    let buckets: [QuotaBucketItem]?
}

private struct QuotaBucketItem: Decodable {
    let bucketId: String?
    let window: String?
    let remainingFraction: Double?
    let resetTime: String?
}
