import Foundation

/// 匿名统计异步请求发送闭包类型（注入给纯策略引擎以支持单元测试脱离真实网络）
public typealias InstallAnalyticsSendAction = @Sendable (URLRequest) async throws -> HTTPURLResponse?

/// 档位 2（仅首次安装 + 仅版本升级，零每日心跳）匿名统计纯策略判定引擎
public enum InstallAnalyticsPolicy {
    /// 固定应用标识
    public static let fixedAppId = "agypulse"
    /// 单次异步上报请求超时秒数（短超时，失败静默忽略）
    public static let requestTimeoutSeconds: TimeInterval = 5.0
    /// 资源总超时秒数
    public static let resourceTimeoutSeconds: TimeInterval = 8.0

    /// 执行一次完整的档位 2 统计评估、构造与发送（仅 HTTP 2xx 持久化版本记录，失败静默忽略以便下次补发）
    @discardableResult
    public static func submitIfNeeded(
        configuration: InstallAnalyticsConfiguration,
        store: InstallAnalyticsStore,
        runtime: InstallAnalyticsRuntimeContext = .current(),
        sendRequest: InstallAnalyticsSendAction
    ) async -> InstallAnalyticsEventKind? {
        guard configuration.canReport else {
            return nil
        }
        let distinctId = store.loadOrCreateDistinctId()
        let reportedVersion = store.loadReportedInstallVersion()
        guard let payload = evaluate(
            configuration: configuration,
            reportedInstallVersion: reportedVersion,
            distinctId: distinctId,
            runtime: runtime
        ),
        let request = makeCaptureRequest(payload: payload, configuration: configuration) else {
            return nil
        }
        do {
            guard let response = try await sendRequest(request),
                  (200 ..< 300).contains(response.statusCode) else {
                return nil
            }
            store.saveReportedInstallVersion(payload.appVersion)
            return payload.event
        } catch {
            return nil
        }
    }

    /// 评估当前启动是否需要发送安装或升级事件；同版本或触发保护策略时返回 `nil`
    public static func evaluate(
        configuration: InstallAnalyticsConfiguration,
        reportedInstallVersion: String?,
        distinctId: String,
        runtime: InstallAnalyticsRuntimeContext
    ) -> InstallAnalyticsPayload? {
        guard configuration.canReport else {
            return nil
        }
        let cleanDistinctId = distinctId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let currentVersion = AppVersionDescriptor.normalizeShortVersion(runtime.appVersion)
        guard isValidUUIDv4(cleanDistinctId), !currentVersion.isEmpty else {
            return nil
        }

        let normalizedReported = reportedInstallVersion
            .map(AppVersionDescriptor.normalizeShortVersion)
            .flatMap { $0.isEmpty ? nil : $0 }

        guard let previousVersion = normalizedReported else {
            return InstallAnalyticsPayload(
                event: .appInstalled,
                distinctId: cleanDistinctId,
                appId: fixedAppId,
                appVersion: currentVersion,
                build: runtime.build,
                arch: runtime.arch,
                osMajor: runtime.osMajor,
                locale: runtime.locale
            )
        }

        guard previousVersion != currentVersion else {
            // 同一版本日常重启或正常使用期间彻底静音，零网络请求、无每日心跳
            return nil
        }

        return InstallAnalyticsPayload(
            event: .appUpgraded,
            distinctId: cleanDistinctId,
            appId: fixedAppId,
            appVersion: currentVersion,
            build: runtime.build,
            arch: runtime.arch,
            osMajor: runtime.osMajor,
            locale: runtime.locale,
            fromVersion: previousVersion,
            toVersion: currentVersion
        )
    }

    /// 校验并构造 PostHog Capture 端点 URL（生产要求 HTTPS，单测放行本地回环 HTTP）
    public static func makeCaptureURL(host: String) -> URL? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let baseURL = URL(string: trimmed),
              let scheme = baseURL.scheme?.lowercased(),
              let hostName = baseURL.host?.lowercased(),
              !hostName.isEmpty else {
            return nil
        }

        let isAllowedScheme = scheme == "https"
            || (scheme == "http" && (hostName == "127.0.0.1" || hostName == "localhost"))
        guard isAllowedScheme else {
            return nil
        }

        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        let cleanedPath = (components?.path ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components?.path = cleanedPath.isEmpty ? "/capture/" : "/\(cleanedPath)/capture/"
        components?.query = nil
        components?.fragment = nil
        return components?.url
    }

    /// 构造带短超时的 PostHog Capture `URLRequest`；命中自动禁用保护时返回 `nil`
    public static func makeCaptureRequest(
        payload: InstallAnalyticsPayload,
        configuration: InstallAnalyticsConfiguration
    ) -> URLRequest? {
        guard configuration.canReport,
              let captureURL = makeCaptureURL(host: configuration.host),
              let body = try? payload.encodedPostHogBody(apiKey: configuration.apiKey) else {
            return nil
        }

        var request = URLRequest(url: captureURL)
        request.httpMethod = "POST"
        request.timeoutInterval = requestTimeoutSeconds
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("AgyPulse/\(payload.appVersion)", forHTTPHeaderField: "User-Agent")
        request.httpBody = body
        return request
    }

    /// 校验是否为合法的 RFC 4122 随机 UUID v4 字符串
    public static func isValidUUIDv4(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = UUID(uuidString: trimmed) else {
            return false
        }
        let bytes = withUnsafeBytes(of: parsed.uuid) { Array($0) }
        guard bytes.count == 16 else { return false }
        let versionNibble = (bytes[6] & 0xF0) >> 4
        let variantBits = (bytes[8] & 0xC0) >> 6
        return versionNibble == 4 && variantBits == 0b10
    }
}
