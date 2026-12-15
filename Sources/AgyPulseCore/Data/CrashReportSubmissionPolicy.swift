import Foundation

/// 匿名崩溃摘要 PostHog 上报载荷（显式写入 `"$ip": null`，仅含异常类型与脱敏调用栈）
public struct CrashAnalyticsPayload: Equatable, Sendable {
    public static let maxStackSummaryLength = 4000

    public let distinctId: String
    public let appId: String
    public let incidentId: String
    public let fingerprint: String
    public let crashTimestamp: String
    public let appVersion: String
    public let build: String
    public let arch: String
    public let osVersion: String
    public let osMajor: String
    public let locale: String
    public let exceptionType: String
    public let exceptionSignal: String
    public let terminationIndicator: String?
    public let faultingQueue: String?
    public let topAppFrame: String?
    public let stackSummary: String

    public init(
        distinctId: String,
        appId: String = InstallAnalyticsPolicy.fixedAppId,
        summary: SanitizedCrashSummary,
        runtime: InstallAnalyticsRuntimeContext = .current()
    ) {
        self.distinctId = distinctId
        self.appId = appId
        self.incidentId = summary.incidentId
        self.fingerprint = summary.fingerprint
        self.crashTimestamp = summary.timestamp
        self.appVersion = summary.appVersion.isEmpty ? runtime.appVersion : summary.appVersion
        self.build = summary.build.isEmpty ? runtime.build : summary.build
        self.arch = summary.arch == "unknown" ? runtime.arch : summary.arch
        self.osVersion = summary.osVersion
        self.osMajor = runtime.osMajor
        self.locale = runtime.locale
        self.exceptionType = summary.exceptionType
        self.exceptionSignal = summary.exceptionSignal
        self.terminationIndicator = summary.terminationIndicator
        self.faultingQueue = summary.faultingThreadQueue
        self.topAppFrame = summary.topAppFrame

        let joinedStack = summary.frames.prefix(15).map(\.formattedLine).joined(separator: "\n")
        if joinedStack.count > Self.maxStackSummaryLength {
            self.stackSummary = String(joinedStack.prefix(Self.maxStackSummaryLength))
        } else {
            self.stackSummary = joinedStack
        }
    }

    /// 序列化为 PostHog `/capture/` 标准 JSON（event = `app_crashed`，显式禁用 IP）
    public func encodedPostHogBody(apiKey: String) throws -> Data {
        let envelope = PostHogCrashEnvelope(
            apiKey: apiKey,
            event: "app_crashed",
            distinctId: distinctId,
            properties: PostHogCrashProperties(
                distinctId: distinctId,
                appId: appId,
                incidentId: incidentId,
                crashFingerprint: fingerprint,
                crashTimestamp: crashTimestamp,
                appVersion: appVersion,
                build: build,
                arch: arch,
                osVersion: osVersion,
                osMajor: osMajor,
                locale: locale,
                exceptionType: exceptionType,
                exceptionSignal: exceptionSignal,
                terminationIndicator: terminationIndicator,
                faultingQueue: faultingQueue,
                topAppFrame: topAppFrame,
                stackSummary: stackSummary
            )
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(envelope)
    }
}

/// 崩溃摘要自动匿名上报与单次启动频控策略引擎（复用 `InstallAnalyticsConfiguration`）
public enum CrashReportSubmissionPolicy {
    public static let maxReportsPerLaunch = 3

    /// 构造带短超时的 PostHog Capture `URLRequest`；命中自动禁用保护时返回 `nil`
    public static func makeCaptureRequest(
        payload: CrashAnalyticsPayload,
        configuration: InstallAnalyticsConfiguration
    ) -> URLRequest? {
        guard configuration.canReport,
              let captureURL = InstallAnalyticsPolicy.makeCaptureURL(host: configuration.host),
              let body = try? payload.encodedPostHogBody(apiKey: configuration.apiKey) else {
            return nil
        }

        var request = URLRequest(url: captureURL)
        request.httpMethod = "POST"
        request.timeoutInterval = InstallAnalyticsPolicy.requestTimeoutSeconds
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("AgyPulse/\(payload.appVersion)", forHTTPHeaderField: "User-Agent")
        request.httpBody = body
        return request
    }

    /// 提交待上报崩溃摘要（去重、单次上限 3 条；仅 HTTP 2xx 标记已上报，失败静默忽略）
    @discardableResult
    public static func submitPendingReports(
        summaries: [SanitizedCrashSummary],
        configuration: InstallAnalyticsConfiguration,
        analyticsStore: InstallAnalyticsStore,
        crashStore: CrashReportStore,
        runtime: InstallAnalyticsRuntimeContext = .current(),
        sendRequest: InstallAnalyticsSendAction
    ) async -> [String] {
        guard configuration.canReport, !summaries.isEmpty else {
            return []
        }

        let distinctId = analyticsStore.loadOrCreateDistinctId()
        let pending = summaries
            .filter { !crashStore.hasReported(incidentId: $0.incidentId) }
            .prefix(maxReportsPerLaunch)

        var deliveredIds: [String] = []
        for summary in pending {
            let payload = CrashAnalyticsPayload(
                distinctId: distinctId,
                summary: summary,
                runtime: runtime
            )
            guard let request = makeCaptureRequest(payload: payload, configuration: configuration) else {
                continue
            }
            do {
                if let response = try await sendRequest(request),
                   (200 ..< 300).contains(response.statusCode) {
                    crashStore.markIncidentReported(summary.incidentId)
                    deliveredIds.append(summary.incidentId)
                }
            } catch {
                continue
            }
        }
        return deliveredIds
    }
}

/// 生成的本地崩溃脱敏导出产物（支持复制摘要、导出 JSON 与直达 GitHub Issue）
public struct CrashDiagnosticArtifacts: Equatable, Sendable {
    public let sanitizedJSON: String
    public let markdownSummary: String
    public let githubIssueURL: URL
    public let suggestedFileName: String

    public init(
        sanitizedJSON: String,
        markdownSummary: String,
        githubIssueURL: URL,
        suggestedFileName: String
    ) {
        self.sanitizedJSON = sanitizedJSON
        self.markdownSummary = markdownSummary
        self.githubIssueURL = githubIssueURL
        self.suggestedFileName = suggestedFileName
    }
}

/// 崩溃摘要导出与 GitHub Issue 预填构造器
public enum CrashDiagnosticReportBuilder {
    private static let maxIssueURLCharacterLength = 6000

    /// 基于脱敏崩溃摘要生成标准 JSON、Markdown 与预填 GitHub Issue 链接
    public static func build(
        summary: SanitizedCrashSummary,
        userNote: String = ""
    ) -> CrashDiagnosticArtifacts {
        let sanitizedNote = QuotaDiagnosticReportBuilder.sanitizeSensitiveText(
            userNote.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let sanitizedJSON = encodeSanitizedJSON(summary: summary, userNote: sanitizedNote)
        let markdown = buildMarkdownSummary(summary: summary, userNote: sanitizedNote)
        let issueURL = buildGitHubIssueURL(summary: summary, markdown: markdown)

        return CrashDiagnosticArtifacts(
            sanitizedJSON: sanitizedJSON,
            markdownSummary: markdown,
            githubIssueURL: issueURL,
            suggestedFileName: "agypulse-crash-\(summary.fingerprint).json"
        )
    }
}

private extension CrashDiagnosticReportBuilder {
    struct EncodableCrashBundle: Encodable {
        let summary: SanitizedCrashSummary
        let userNote: String
    }

    static func encodeSanitizedJSON(summary: SanitizedCrashSummary, userNote: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(EncodableCrashBundle(summary: summary, userNote: userNote)),
              let raw = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return QuotaDiagnosticReportBuilder.sanitizeSensitiveText(raw)
    }

    static func buildMarkdownSummary(summary: SanitizedCrashSummary, userNote: String) -> String {
        let versionLine = summary.build.isEmpty
            ? summary.appVersion
            : "\(summary.appVersion) (\(summary.build))"
        let stackLines = summary.frames.map(\.formattedLine).joined(separator: "\n")
        let noteBlock = userNote.isEmpty ? "" : "\n- 补充现象：\(userNote)"
        let topFrameLine = summary.topAppFrame ?? "-"
        let queueLine = summary.faultingThreadQueue ?? "-"

        let rawMarkdown = """
        ### 崩溃环境
        - 应用版本：\(versionLine)
        - 系统版本：\(summary.osVersion) (`\(summary.arch)`)
        - 异常类型：`\(summary.exceptionType)` / `\(summary.exceptionSignal)`
        - 指纹 / Incident：`\(summary.fingerprint)` / `\(summary.incidentId)`
        - 崩溃时间：\(summary.timestamp)
        - 触发队列：`\(queueLine)`
        - 顶层应用帧：`\(topFrameLine)`\(noteBlock)

        ### 脱敏崩溃调用栈
        ```text
        \(stackLines)
        ```
        """
        return QuotaDiagnosticReportBuilder.sanitizeSensitiveText(rawMarkdown)
    }

    static func buildGitHubIssueURL(summary: SanitizedCrashSummary, markdown: String) -> URL {
        let frameHint = summary.topAppFrame.map { String($0.prefix(64)) } ?? summary.exceptionSignal
        let title = "[Crash] \(summary.exceptionType) (\(summary.exceptionSignal)) - \(frameHint)"
        if let candidate = composeIssueURL(title: title, body: markdown),
           candidate.absoluteString.count <= maxIssueURLCharacterLength {
            return candidate
        }
        let truncated = String(markdown.prefix(2400))
            + "\n...（堆栈过长已截断，完整脱敏摘要已复制到剪贴板，请直接粘贴替换）"
        if let candidate = composeIssueURL(title: title, body: truncated),
           candidate.absoluteString.count <= maxIssueURLCharacterLength {
            return candidate
        }
        let fallback = "版本：\(summary.appVersion)\n指纹：\(summary.fingerprint)\n\n完整脱敏崩溃摘要已复制到剪贴板，请直接在此粘贴："
        return composeIssueURL(title: title, body: fallback)
            ?? URL(string: QuotaDiagnosticReportBuilder.newIssueBaseURLString)
            ?? URL(fileURLWithPath: "/")
    }

    static func composeIssueURL(title: String, body: String) -> URL? {
        var components = URLComponents(string: QuotaDiagnosticReportBuilder.newIssueBaseURLString)
        components?.queryItems = [
            URLQueryItem(name: "labels", value: "bug,crash"),
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "body", value: body),
        ]
        return components?.url
    }
}

private struct PostHogCrashEnvelope: Encodable {
    let apiKey: String
    let event: String
    let distinctId: String
    let properties: PostHogCrashProperties

    enum CodingKeys: String, CodingKey {
        case apiKey = "api_key"
        case event
        case distinctId = "distinct_id"
        case properties
    }
}

private struct PostHogCrashProperties: Encodable {
    let distinctId: String
    let appId: String
    let incidentId: String
    let crashFingerprint: String
    let crashTimestamp: String
    let appVersion: String
    let build: String
    let arch: String
    let osVersion: String
    let osMajor: String
    let locale: String
    let exceptionType: String
    let exceptionSignal: String
    let terminationIndicator: String?
    let faultingQueue: String?
    let topAppFrame: String?
    let stackSummary: String

    enum CodingKeys: String, CodingKey {
        case ip = "$ip"
        case distinctId = "distinct_id"
        case appId = "app_id"
        case incidentId = "incident_id"
        case crashFingerprint = "crash_fingerprint"
        case crashTimestamp = "crash_timestamp"
        case appVersion = "app_version"
        case build
        case arch
        case osVersion = "os_version"
        case osMajor = "os_major"
        case locale
        case exceptionType = "exception_type"
        case exceptionSignal = "exception_signal"
        case terminationIndicator = "termination_indicator"
        case faultingQueue = "faulting_queue"
        case topAppFrame = "top_app_frame"
        case stackSummary = "stack_summary"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // 显式写入 "$ip": null，从客户端层面禁用服务端 IP 与地理位置记录
        try container.encodeNil(forKey: .ip)
        try container.encode(distinctId, forKey: .distinctId)
        try container.encode(appId, forKey: .appId)
        try container.encode(incidentId, forKey: .incidentId)
        try container.encode(crashFingerprint, forKey: .crashFingerprint)
        try container.encode(crashTimestamp, forKey: .crashTimestamp)
        try container.encode(appVersion, forKey: .appVersion)
        try container.encode(build, forKey: .build)
        try container.encode(arch, forKey: .arch)
        try container.encode(osVersion, forKey: .osVersion)
        try container.encode(osMajor, forKey: .osMajor)
        try container.encode(locale, forKey: .locale)
        try container.encode(exceptionType, forKey: .exceptionType)
        try container.encode(exceptionSignal, forKey: .exceptionSignal)
        try container.encodeIfPresent(terminationIndicator, forKey: .terminationIndicator)
        try container.encodeIfPresent(faultingQueue, forKey: .faultingQueue)
        try container.encodeIfPresent(topAppFrame, forKey: .topAppFrame)
        try container.encode(stackSummary, forKey: .stackSummary)
    }
}
