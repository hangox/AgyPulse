import Darwin
import Foundation

/// 外部子进程执行抽象协议（支持在单元测试中注入离线 Mock）
public protocol CommandRunning: Sendable {
    func run(executablePath: String, arguments: [String]) throws -> String
}

/// 默认基于 Foundation.Process 的本地命令执行器
public struct ProcessCommandRunner: CommandRunning {
    public init() {}

    public func run(executablePath: String, arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return SQLiteDatabaseHelper.lossyUTF8String(from: data)
    }
}

/// ps 输出解析出的候选 language_server 进程信息
public struct LanguageServerProcessCandidate: Equatable, Sendable {
    public var pid: Int
    public var csrfToken: String
    public var isAntigravityPreferred: Bool

    public init(pid: Int, csrfToken: String, isAntigravityPreferred: Bool) {
        self.pid = pid
        self.csrfToken = csrfToken
        self.isAntigravityPreferred = isAntigravityPreferred
    }
}

/// 已锁定可用的本地 Language Server HTTP Connect 端点
public struct LanguageServerEndpoint: Equatable, Sendable {
    public var baseURL: String
    public var csrfToken: String

    public init(baseURL: String, csrfToken: String) {
        self.baseURL = baseURL
        self.csrfToken = csrfToken
    }
}

/// Antigravity 本地 Language Server 自动发现、配额拉取与模型目录同步客户端
public actor LanguageServerQuotaClient {
    public static let quotaCacheTTL: TimeInterval = 15.0
    public static let modelCatalogTTL: TimeInterval = 120.0
    public static let probeTimeoutSec: TimeInterval = 1.5
    public static let rpcTimeoutSec: TimeInterval = 3.0

    static let quotaRPCPath =
        "/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary"
    static let userStatusRPCPath =
        "/exa.language_server_pb.LanguageServerService/GetUserStatus"

    private let commandRunner: any CommandRunning
    private let urlSession: URLSession
    let modelCatalog: ModelCatalog
    let daemonDirectory: URL?
    let isProcessAlive: @Sendable (Int) -> Bool
    private let environmentProvider: @Sendable () -> [String: String]
    let nowProvider: @Sendable () -> Date

    var cachedEndpoint: LanguageServerEndpoint?
    var cachedQuotas: [QuotaBucket] = []
    var quotaRevision: UInt64 = 0
    var lastQuotaSyncTime: TimeInterval = 0
    var lastModelSyncTime: TimeInterval = 0
    var regressionGuard = QuotaResetRegressionGuard()
    var lastObservedAccountKey: String?

    /// 默认基于 POSIX kill(pid, 0) 检测本机进程是否仍在存活
    public static func isLocalProcessAlive(_ pid: Int) -> Bool {
        guard pid > 0 else { return false }
        return Darwin.kill(pid_t(pid), 0) == 0 || errno == EPERM
    }

    public static func makeLightweightSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    public init(
        commandRunner: any CommandRunning = ProcessCommandRunner(),
        urlSession: URLSession = LanguageServerQuotaClient.makeLightweightSession(),
        modelCatalog: ModelCatalog = .shared,
        daemonDirectory: URL? = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/daemon"),
        isProcessAlive: @escaping @Sendable (Int) -> Bool = LanguageServerQuotaClient.isLocalProcessAlive,
        environmentProvider: @escaping @Sendable () -> [String: String] = {
            ProcessInfo.processInfo.environment
        },
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.commandRunner = commandRunner
        self.urlSession = urlSession
        self.modelCatalog = modelCatalog
        self.daemonDirectory = daemonDirectory
        self.isProcessAlive = isProcessAlive
        self.environmentProvider = environmentProvider
        self.nowProvider = nowProvider
    }

    /// 返回当前已缓存的活跃端点
    public func currentCachedEndpoint() -> LanguageServerEndpoint? {
        cachedEndpoint
    }

    /// 零等待返回当前已缓存的配额列表（供本地快速刷新主路径直接读取）
    public func cachedQuotaSnapshot() -> [QuotaBucket] { cachedQuotas }

    /// 零等待返回当前已缓存的配额列表与单调递增版本号（用于防止并发覆写回退）
    public func cachedQuotaSnapshotWithRevision() -> (quotas: [QuotaBucket], revision: UInt64) {
        (cachedQuotas, quotaRevision)
    }

    /// 判断当前配额缓存是否已过期或为空（含重置边界 3s 短冷却）
    public func isQuotaCacheStale() -> Bool {
        if cachedQuotas.isEmpty || lastQuotaSyncTime <= 0 { return true }
        let now = nowProvider()
        return (now.timeIntervalSince1970 - lastQuotaSyncTime) >= effectiveQuotaTTL(now: now)
    }

    /// 判断动态模型目录缓存是否已过期
    public func isModelCatalogStale() -> Bool {
        if lastModelSyncTime <= 0 { return true }
        return (nowProvider().timeIntervalSince1970 - lastModelSyncTime) >= Self.modelCatalogTTL
    }

    /// 拉取配额摘要列表（默认 15s TTL / 重置边界 3s；支持 daemon 端点变更自动重连与过期 5h 桶回补）
    public func fetchQuotaSummary(forceRefresh: Bool = false) async -> [QuotaBucket] {
        let now = nowProvider()
        let nowTs = now.timeIntervalSince1970
        if !forceRefresh, nowTs - lastQuotaSyncTime < effectiveQuotaTTL(now: now), !cachedQuotas.isEmpty {
            return cachedQuotas
        }

        let previousEndpoint = cachedEndpoint
        invalidateCachedEndpointIfDaemonChanged()
        if let buckets = await performQuotaFetchWithRetry() {
            let switchedEndpoint = previousEndpoint != nil
                && cachedEndpoint != nil
                && previousEndpoint != cachedEndpoint
            return await finalizeAndStoreQuotaBuckets(
                buckets,
                now: nowProvider(),
                bypassRegressionCheck: switchedEndpoint
            )
        }
        return cachedQuotas
    }

    /// 同步动态模型名称目录（默认 120s TTL 缓存；若端点失联则自动清缓存并重发现重试）
    @discardableResult
    public func syncModelCatalog(forceRefresh: Bool = false) async -> Int {
        let nowTs = nowProvider().timeIntervalSince1970
        if !forceRefresh, nowTs - lastModelSyncTime < Self.modelCatalogTTL, lastModelSyncTime > 0 {
            return 0
        }

        if let data = await performRPCCallWithRediscovery(path: Self.userStatusRPCPath) {
            return applyUserStatusIdentityAndCatalog(from: data).mergedCount
        }
        return 0
    }

    // MARK: - 内部端点发现、试探与自动重连

    private struct DiscoveryResult {
        let endpoint: LanguageServerEndpoint
        let initialQuotaBuckets: [QuotaBucket]?
    }

    private func performQuotaFetchWithRetry() async -> [QuotaBucket]? {
        if let existing = cachedEndpoint {
            if let data = await postRPC(endpoint: existing, path: Self.quotaRPCPath, timeout: Self.rpcTimeoutSec),
               let buckets = try? Self.parseQuotaBuckets(from: data) {
                return buckets
            }
            cachedEndpoint = nil
        }

        guard let discovered = await discoverEndpoint() else { return nil }
        cachedEndpoint = discovered.endpoint
        if let preFetched = discovered.initialQuotaBuckets {
            return preFetched
        }
        guard let data = await postRPC(
            endpoint: discovered.endpoint,
            path: Self.quotaRPCPath,
            timeout: Self.rpcTimeoutSec
        ),
        let buckets = try? Self.parseQuotaBuckets(from: data) else {
            cachedEndpoint = nil
            return nil
        }
        return buckets
    }
}

// MARK: - 内部端点发现、试探与 HTTP Connect RPC 请求扩展

extension LanguageServerQuotaClient {
    func performRPCCallWithRediscovery(path: String, skipInitialQuotaStore: Bool = false) async -> Data? {
        invalidateCachedEndpointIfDaemonChanged()
        if let existing = cachedEndpoint {
            if let data = await postRPC(endpoint: existing, path: path, timeout: Self.rpcTimeoutSec) {
                return data
            }
            cachedEndpoint = nil
        }

        guard let discovered = await discoverEndpoint() else { return nil }
        cachedEndpoint = discovered.endpoint
        if !skipInitialQuotaStore, let buckets = discovered.initialQuotaBuckets {
            cachedQuotas = regressionGuard.reconcile(
                previous: cachedQuotas,
                incoming: buckets,
                now: nowProvider()
            )
            lastQuotaSyncTime = nowProvider().timeIntervalSince1970
            quotaRevision &+= 1
        }
        if let data = await postRPC(endpoint: discovered.endpoint, path: path, timeout: Self.rpcTimeoutSec) {
            return data
        }
        cachedEndpoint = nil
        return nil
    }

    func resolveEndpointForDiagnostics() async -> LanguageServerEndpoint? {
        invalidateCachedEndpointIfDaemonChanged()
        if let existing = cachedEndpoint { return existing }
        guard let discovered = await discoverEndpoint() else { return nil }
        cachedEndpoint = discovered.endpoint
        return discovered.endpoint
    }

    private func discoverEndpoint() async -> DiscoveryResult? {
        if let envResult = await probeEnvironmentEndpoint() {
            return envResult
        }
        if let daemonResult = await probeDaemonDirectoryEndpoints() {
            return daemonResult
        }

        guard let psOutput = try? commandRunner.run(
            executablePath: "/bin/ps",
            arguments: ["-eo", "pid,args"]
        ) else {
            return nil
        }

        let candidates = Self.parseLanguageServerCandidates(fromPsOutput: psOutput)
        for candidate in candidates {
            if let matched = await probeCandidatePorts(candidate) {
                return matched
            }
        }
        return nil
    }

    private func probeDaemonDirectoryEndpoints() async -> DiscoveryResult? {
        guard let daemonDirectory else { return nil }
        let entries = LanguageServerDiscoveryParser.loadDaemonDiscoveries(
            in: daemonDirectory,
            isProcessAlive: isProcessAlive
        )
        for item in entries {
            let endpoint = LanguageServerEndpoint(
                baseURL: "http://127.0.0.1:\(item.httpPort)",
                csrfToken: item.csrfToken
            )
            if let matched = await probeSingleEndpoint(endpoint) {
                return matched
            }
        }
        return nil
    }

    private func probeEnvironmentEndpoint() async -> DiscoveryResult? {
        let env = environmentProvider()
        guard let rawAddr = env["ANTIGRAVITY_LS_ADDRESS"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let rawCsrf = env["ANTIGRAVITY_CSRF_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawAddr.isEmpty,
              !rawCsrf.isEmpty else {
            return nil
        }
        let envEndpoint = LanguageServerEndpoint(
            baseURL: Self.normalizeBaseURL(rawAddr),
            csrfToken: rawCsrf
        )
        return await probeSingleEndpoint(envEndpoint)
    }

    private func probeCandidatePorts(
        _ candidate: LanguageServerProcessCandidate
    ) async -> DiscoveryResult? {
        guard let lsofOutput = try? commandRunner.run(
            executablePath: "/usr/sbin/lsof",
            arguments: ["-nP", "-a", "-p", "\(candidate.pid)", "-iTCP", "-sTCP:LISTEN"]
        ) else {
            return nil
        }
        let ports = Self.parseListeningPorts(fromLsofOutput: lsofOutput)
        for port in ports {
            let probeEndpoint = LanguageServerEndpoint(
                baseURL: "http://127.0.0.1:\(port)",
                csrfToken: candidate.csrfToken
            )
            if let matched = await probeSingleEndpoint(probeEndpoint) {
                return matched
            }
        }
        return nil
    }

    private func probeSingleEndpoint(_ endpoint: LanguageServerEndpoint) async -> DiscoveryResult? {
        guard let data = await postRPC(
            endpoint: endpoint,
            path: Self.quotaRPCPath,
            timeout: Self.probeTimeoutSec
        ),
        Self.isValidJSONObject(data) else {
            return nil
        }
        return DiscoveryResult(
            endpoint: endpoint,
            initialQuotaBuckets: try? Self.parseQuotaBuckets(from: data)
        )
    }

    func postRPC(endpoint: LanguageServerEndpoint, path: String, timeout: TimeInterval) async -> Data? {
        guard let url = URL(string: "\(endpoint.baseURL)\(path)") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(endpoint.csrfToken, forHTTPHeaderField: "x-codeium-csrf-token")
        request.httpBody = Data("{}".utf8)

        guard let (data, response) = try? await urlSession.data(for: request),
              let httpResp = response as? HTTPURLResponse,
              httpResp.statusCode == 200 else {
            return nil
        }
        return data
    }

    private static func normalizeBaseURL(_ rawAddress: String) -> String {
        let trimmed = rawAddress.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") { return trimmed }
        return "http://\(trimmed)"
    }

    private static func isValidJSONObject(_ data: Data) -> Bool {
        guard !data.isEmpty, let obj = try? JSONSerialization.jsonObject(with: data) else { return false }
        return obj is [String: Any]
    }
}

// MARK: - 公开静态解析门面

public extension LanguageServerQuotaClient {
    static func parseDaemonDiscoveryJSON(_ data: Data, fileModifiedTimeSec: Double = 0) -> LanguageServerDaemonDiscovery? {
        LanguageServerDiscoveryParser.parseDaemonDiscoveryJSON(data, fileModifiedTimeSec: fileModifiedTimeSec)
    }

    static func sortDaemonDiscoveries(
        _ items: [LanguageServerDaemonDiscovery],
        isProcessAlive: (Int) -> Bool
    ) -> [LanguageServerDaemonDiscovery] {
        LanguageServerDiscoveryParser.sortDaemonDiscoveries(items, isProcessAlive: isProcessAlive)
    }

    static func parseLanguageServerCandidates(fromPsOutput output: String) -> [LanguageServerProcessCandidate] {
        LanguageServerDiscoveryParser.parseCandidates(fromPsOutput: output)
    }

    static func parseListeningPorts(fromLsofOutput output: String) -> [Int] {
        LanguageServerDiscoveryParser.parseListeningPorts(fromLsofOutput: output)
    }

    static func parseQuotaBuckets(from jsonData: Data) throws -> [QuotaBucket] {
        try LanguageServerDiscoveryParser.parseQuotaBuckets(from: jsonData)
    }
}
