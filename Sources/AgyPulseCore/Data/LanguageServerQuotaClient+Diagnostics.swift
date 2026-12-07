import Foundation

/// 脱敏后的 Antigravity Language Server daemon 发现条目（严格剔除 csrfToken）
public struct DaemonDiagnosticItem: Codable, Equatable, Sendable {
    public let fileName: String
    public let pid: Int
    public let isAlive: Bool
    public let httpPort: Int
    public let lsVersion: String?
    public let fileModifiedAtISO: String
    public let isSelectedEndpoint: Bool

    public init(
        fileName: String,
        pid: Int,
        isAlive: Bool,
        httpPort: Int,
        lsVersion: String?,
        fileModifiedAtISO: String,
        isSelectedEndpoint: Bool
    ) {
        self.fileName = fileName
        self.pid = pid
        self.isAlive = isAlive
        self.httpPort = httpPort
        self.lsVersion = lsVersion
        self.fileModifiedAtISO = fileModifiedAtISO
        self.isSelectedEndpoint = isSelectedEndpoint
    }
}

/// 脱敏后的 `RetrieveUserQuotaSummary` 原始桶快照
public struct RawQuotaBucketDiagnostic: Codable, Equatable, Sendable {
    public let bucketId: String
    public let group: String
    public let window: String
    public let remainingFraction: Double?
    public let resetTime: String?
    public let description: String?

    public init(
        bucketId: String,
        group: String,
        window: String,
        remainingFraction: Double?,
        resetTime: String?,
        description: String?
    ) {
        self.bucketId = bucketId
        self.group = group
        self.window = window
        self.remainingFraction = remainingFraction
        self.resetTime = resetTime
        self.description = description
    }
}

/// 脱敏后的 `GetUserStatus.clientModelConfigs` 单模型配额快照（仅白名单模型名与配额字段）
public struct RawUserStatusModelQuotaDiagnostic: Codable, Equatable, Sendable {
    public let label: String
    public let modelId: String?
    public let remainingFraction: Double?
    public let resetTime: String?

    public init(
        label: String,
        modelId: String?,
        remainingFraction: Double?,
        resetTime: String?
    ) {
        self.label = label
        self.modelId = modelId
        self.remainingFraction = remainingFraction
        self.resetTime = resetTime
    }
}

/// 供排障与 GitHub PR 使用的全量脱敏配额诊断载荷
public struct QuotaRawDiagnosticPayload: Codable, Equatable, Sendable {
    public let capturedAtISO: String
    public let activeEndpointPort: Int?
    public let daemonEntries: [DaemonDiagnosticItem]
    public let summaryBuckets: [RawQuotaBucketDiagnostic]
    public let userStatusModelQuotas: [RawUserStatusModelQuotaDiagnostic]
    public let cachedQuotas: [QuotaBucket]
    public let heldRegressionBucketIDs: [String]
    public let quotaRevision: UInt64

    public init(
        capturedAtISO: String,
        activeEndpointPort: Int?,
        daemonEntries: [DaemonDiagnosticItem],
        summaryBuckets: [RawQuotaBucketDiagnostic],
        userStatusModelQuotas: [RawUserStatusModelQuotaDiagnostic],
        cachedQuotas: [QuotaBucket],
        heldRegressionBucketIDs: [String],
        quotaRevision: UInt64
    ) {
        self.capturedAtISO = capturedAtISO
        self.activeEndpointPort = activeEndpointPort
        self.daemonEntries = daemonEntries
        self.summaryBuckets = summaryBuckets
        self.userStatusModelQuotas = userStatusModelQuotas
        self.cachedQuotas = cachedQuotas
        self.heldRegressionBucketIDs = heldRegressionBucketIDs
        self.quotaRevision = quotaRevision
    }
}

/// `LanguageServerQuotaClient` 脱敏原始配额现场采集扩展
extension LanguageServerQuotaClient {
    /// 实时采集脱敏原始 daemon 列表、双接口配额响应及本地缓存/防回退状态
    public func captureSanitizedDiagnostics() async -> QuotaRawDiagnosticPayload {
        let now = nowProvider()
        let endpoint = await resolveEndpointForDiagnostics()
        let activePort = endpoint.flatMap { URL(string: $0.baseURL)?.port }
        let daemons = collectSanitizedDaemonItems(selectedEndpoint: endpoint)

        var rawSummaryBuckets: [RawQuotaBucketDiagnostic] = []
        var rawModelQuotas: [RawUserStatusModelQuotaDiagnostic] = []
        if let endpoint {
            if let summaryData = await postRPC(endpoint: endpoint, path: Self.quotaRPCPath, timeout: Self.rpcTimeoutSec) {
                rawSummaryBuckets = Self.parseRawSummaryDiagnostics(from: summaryData)
            }
            if let statusData = await postRPC(endpoint: endpoint, path: Self.userStatusRPCPath, timeout: Self.rpcTimeoutSec) {
                rawModelQuotas = Self.parseRawUserStatusModelDiagnostics(from: statusData)
            }
        }

        return QuotaRawDiagnosticPayload(
            capturedAtISO: TelemetryCopyFormatter.formatISO8601String(now),
            activeEndpointPort: activePort,
            daemonEntries: daemons,
            summaryBuckets: rawSummaryBuckets,
            userStatusModelQuotas: rawModelQuotas,
            cachedQuotas: cachedQuotas,
            heldRegressionBucketIDs: regressionGuard.activeHeldBucketIDs,
            quotaRevision: quotaRevision
        )
    }

    static func parseRawSummaryDiagnostics(from data: Data) -> [RawQuotaBucketDiagnostic] {
        guard let decoded = try? JSONDecoder().decode(RawSummaryDiagEnvelope.self, from: data) else {
            return []
        }
        var items: [RawQuotaBucketDiagnostic] = []
        for group in decoded.response?.groups ?? [] {
            let groupName = group.displayName ?? ""
            for bucket in group.buckets ?? [] {
                items.append(
                    RawQuotaBucketDiagnostic(
                        bucketId: bucket.bucketId ?? "",
                        group: groupName,
                        window: bucket.window ?? "",
                        remainingFraction: bucket.remainingFraction,
                        resetTime: bucket.resetTime,
                        description: bucket.description
                    )
                )
            }
        }
        return items
    }

    static func parseRawUserStatusModelDiagnostics(from data: Data) -> [RawUserStatusModelQuotaDiagnostic] {
        guard let decoded = try? JSONDecoder().decode(RawUserStatusDiagEnvelope.self, from: data) else {
            return []
        }
        let configs = decoded.userStatus?.cascadeModelConfigData?.clientModelConfigs ?? []
        return configs.compactMap { item in
            let label = item.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !label.isEmpty else { return nil }
            return RawUserStatusModelQuotaDiagnostic(
                label: label,
                modelId: item.modelOrAlias?.model,
                remainingFraction: item.quotaInfo?.remainingFraction,
                resetTime: item.quotaInfo?.resetTime
            )
        }
    }
}

private extension LanguageServerQuotaClient {
    func collectSanitizedDaemonItems(selectedEndpoint: LanguageServerEndpoint?) -> [DaemonDiagnosticItem] {
        guard let daemonDirectory,
              let files = try? FileManager.default.contentsOfDirectory(atPath: daemonDirectory.path) else {
            return []
        }
        var records: [(mtime: Double, item: DaemonDiagnosticItem)] = []
        for name in files where name.hasSuffix(".json") {
            let url = daemonDirectory.appendingPathComponent(name, isDirectory: false)
            guard let data = try? Data(contentsOf: url) else { continue }
            let mtime = FastFileStat.modificationSec(path: url.path)
            guard let parsed = LanguageServerDiscoveryParser.parseDaemonDiscoveryJSON(data, fileModifiedTimeSec: mtime) else {
                continue
            }
            let endpointMatches = selectedEndpoint?.baseURL == "http://127.0.0.1:\(parsed.httpPort)"
                && selectedEndpoint?.csrfToken == parsed.csrfToken
            let alive = parsed.pid <= 0 || isProcessAlive(parsed.pid)
            let mtimeISO = TelemetryCopyFormatter.formatISO8601String(Date(timeIntervalSince1970: mtime))
            let item = DaemonDiagnosticItem(
                fileName: name,
                pid: parsed.pid,
                isAlive: alive,
                httpPort: parsed.httpPort,
                lsVersion: parsed.lsVersion,
                fileModifiedAtISO: mtimeISO,
                isSelectedEndpoint: endpointMatches
            )
            records.append((mtime, item))
        }
        return records
            .sorted { lhs, rhs in
                if abs(lhs.mtime - rhs.mtime) > 0.000_5 {
                    return lhs.mtime > rhs.mtime
                }
                return lhs.item.pid > rhs.item.pid
            }
            .map(\.item)
    }
}

private struct RawSummaryDiagEnvelope: Decodable {
    let response: RawSummaryDiagBody?
}

private struct RawSummaryDiagBody: Decodable {
    let groups: [RawSummaryDiagGroup]?
}

private struct RawSummaryDiagGroup: Decodable {
    let displayName: String?
    let buckets: [RawSummaryDiagBucket]?
}

private struct RawSummaryDiagBucket: Decodable {
    let bucketId: String?
    let window: String?
    let remainingFraction: Double?
    let resetTime: String?
    let description: String?
}

private struct RawUserStatusDiagEnvelope: Decodable {
    let userStatus: RawUserStatusDiagBody?
}

private struct RawUserStatusDiagBody: Decodable {
    let cascadeModelConfigData: RawUserStatusCascadeData?
}

private struct RawUserStatusCascadeData: Decodable {
    let clientModelConfigs: [RawUserStatusClientConfig]?
}

private struct RawUserStatusClientConfig: Decodable {
    let label: String?
    let modelOrAlias: RawUserStatusModelAlias?
    let quotaInfo: RawUserStatusQuotaInfo?
}

private struct RawUserStatusModelAlias: Decodable {
    let model: String?
}

private struct RawUserStatusQuotaInfo: Decodable {
    let remainingFraction: Double?
    let resetTime: String?
}
