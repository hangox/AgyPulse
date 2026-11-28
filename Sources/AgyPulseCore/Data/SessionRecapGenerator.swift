import Foundation
import os

/// 静态会话 Recap 生成过程错误（全中文提示，便于设置页连通测试展示）
public enum SessionRecapError: Error, LocalizedError, Equatable, Sendable {
    case localOnlyModeEnabled
    case agyExecutableNotFound
    case agyTimedOut
    case agyBusySkipped
    case agyExecutionFailed(String)
    case missingBaseURL
    case invalidBaseURL
    case missingAPIKey
    case missingModel
    case networkFailure(String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .localOnlyModeEnabled: return "当前为仅本地模式，无需联网总结"
        case .agyExecutableNotFound: return "未找到 agy CLI，请在设置中检查可执行文件路径"
        case .agyTimedOut: return "agy CLI 响应超时（可能受本机 MCP 服务启动阻塞影响）"
        case .agyBusySkipped: return "已有 agy 任务正在运行，已跳过后台排队"
        case .agyExecutionFailed(let detail): return detail.isEmpty ? "agy CLI 调用失败" : "agy CLI 调用失败：\(detail)"
        case .missingBaseURL: return "请填写 OpenAI 兼容接口 Base URL"
        case .invalidBaseURL: return "Base URL 格式无效"
        case .missingAPIKey: return "请填写 API Key"
        case .missingModel: return "请填写模型名称"
        case .networkFailure(let detail): return "请求失败：\(detail)"
        case .emptyResponse: return "模型未返回有效文本摘要"
        }
    }
}

/// 静态会话 Recap 异步生成器（支持复用本机 agy CLI 与 OpenAI 兼容 HTTP 接口）
public enum SessionRecapGenerator {
    private static let maxSanitizedLength = 120

    /// 解析本机可用的 agy CLI 路径（优先用户填写路径，再扫描常见安装位置）
    public static func resolveAgyExecutablePath(configuredPath: String) -> String? {
        let trimmed = configuredPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates: [String]
        if !trimmed.isEmpty {
            let expanded = (trimmed as NSString).expandingTildeInPath
            candidates = [expanded]
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            candidates = [
                "\(home)/.local/bin/agy",
                "/opt/homebrew/bin/agy",
                "/usr/local/bin/agy",
            ]
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// 解析并校验 HTTP/HTTPS Base URL，返回去除尾斜杠的规范字串及 URL
    internal static func parseValidatedHTTPBaseURL(_ rawBaseURL: String) -> (clean: String, url: URL)? {
        let trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let clean = trimmed.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        guard let url = URL(string: clean),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }
        return (clean, url)
    }

    /// 规范化 OpenAI 兼容接口 URL（自动补齐 `/v1/chat/completions` 或 `/chat/completions`）
    public static func normalizeOpenAIChatCompletionsURL(_ rawBaseURL: String) -> URL? {
        guard let (clean, url) = parseValidatedHTTPBaseURL(rawBaseURL) else {
            return nil
        }

        let lowerPath = url.path.lowercased()
        if lowerPath.hasSuffix("/chat/completions") {
            return url
        }
        if lowerPath.hasSuffix("/v1") || lowerPath.hasSuffix("/v1beta") {
            return URL(string: "\(clean)/chat/completions")
        }
        return URL(string: "\(clean)/v1/chat/completions")
    }

    /// 判断模型 ID 是否已自带推理档位后缀（避免与 `--effort` 冲突覆盖）
    public static func modelHasExplicitEffortSuffix(_ model: String) -> Bool {
        let lower = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let suffixes = ["-low", "-medium", "-high", "-xhigh", "-max"]
        return suffixes.contains { lower.hasSuffix($0) }
    }

    /// 构造调用 `agy` 摘要生成时的标准命令行参数
    public static func buildAgyArguments(prompt: String, model: String) -> [String] {
        var args = ["-p", prompt, "--model", model]
        if !modelHasExplicitEffortSuffix(model) {
            args.append(contentsOf: ["--effort", "low"])
        }
        args.append(contentsOf: [
            "--disable-slash-commands",
            "--settings", #"{"notifications":false,"statusLine":{"enabled":false}}"#,
            "--output-format", "text",
            "--print-timeout", "25s",
        ])
        return args
    }

    /// 清洗模型返回正文：剥离 Markdown 标记与常见前缀并限长 120 字符
    public static func sanitizeRecapOutput(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        var text = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["recap:", "Recap:", "RECAP:", "总结：", "总结:", "回顾：", "回顾:", "摘要：", "摘要:"]
        for prefix in prefixes where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        guard text.count > maxSanitizedLength else { return text }
        let prefix = String(text.prefix(maxSanitizedLength - 1)).trimmingCharacters(in: .whitespaces)
        return "\(prefix)…"
    }

    /// 根据当前偏好调用配置引擎生成一句话/两句话回顾摘要（兼容旧签名）
    public static func generate(
        context: SessionRecapContext,
        preferences: SessionRecapPreferences,
        apiKey: String
    ) async throws -> (summary: String, engineLabel: String) {
        let result = try await generateWithDetails(context: context, preferences: preferences, apiKey: apiKey)
        return (result.summary, result.engineLabel)
    }

    /// 生成回顾摘要并返回实际生效模型与退备元数据（支持基于实时配额顺序编排）
    public static func generateWithDetails(
        context: SessionRecapContext,
        preferences: SessionRecapPreferences,
        apiKey: String,
        availableAgyModels: [RecapModelOption] = [],
        quotas: [QuotaBucket] = [],
        cooldownStore: SessionRecapModelCooldownStore = .shared,
        acquirePolicy: AgySubprocessAcquirePolicy = .wait
    ) async throws -> SessionRecapGenerationResult {
        let prompt = SessionRecapContextExtractor.buildPrompt(from: context)
        return try await executePrompt(
            prompt,
            preferences: preferences,
            apiKey: apiKey,
            routing: AgyRoutingContext(
                availableModels: availableAgyModels,
                quotas: quotas,
                cooldownStore: cooldownStore,
                acquirePolicy: acquirePolicy
            )
        )
    }

    /// 在设置页测试当前 Recap 推理引擎是否连通可用，并返回耗时及实际生效模型描述
    public static func testConnection(
        preferences: SessionRecapPreferences,
        apiKey: String,
        availableAgyModels: [RecapModelOption] = [],
        quotas: [QuotaBucket] = [],
        cooldownStore: SessionRecapModelCooldownStore = .shared
    ) async -> Result<String, SessionRecapError> {
        let start = DispatchTime.now().uptimeNanoseconds
        cooldownStore.clearGlobalAgyBackoff()
        do {
            let result = try await executePrompt(
                "仅回复两个汉字：正常",
                preferences: preferences,
                apiKey: apiKey,
                routing: AgyRoutingContext(
                    availableModels: availableAgyModels,
                    quotas: quotas,
                    cooldownStore: cooldownStore,
                    respectGlobalBackoff: false
                )
            )
            let elapsedSec = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000.0
            if preferences.engineMode == .antigravityCLI {
                if result.fallbackFromModelId != nil {
                    return .success(String(format: "连接正常（已退备至 %@，%.1fs）", result.usedModelId, elapsedSec))
                }
                return .success(String(format: "连接正常（%.1fs · %@）", elapsedSec, result.usedModelId))
            }
            return .success(String(format: "连接正常（%.1fs）", elapsedSec))
        } catch let error as SessionRecapError {
            return .failure(error)
        } catch {
            return .failure(.networkFailure(error.localizedDescription))
        }
    }
    /// 在全局并发闸门保护下运行指定参数的 `agy` 子进程并返回标准输出文本（供摘要生成与模型列表拉取共用）
    internal static func runAgySubprocess(
        configuredPath: String,
        arguments: [String],
        acquirePolicy: AgySubprocessAcquirePolicy = .wait,
        gate: AgySubprocessConcurrencyGate = .shared
    ) async throws -> String {
        guard let execPath = resolveAgyExecutablePath(configuredPath: configuredPath) else {
            throw SessionRecapError.agyExecutableNotFound
        }

        return try await gate.withPermit(policy: acquirePolicy) {
            let box = AgyProcessRunnerBox(executablePath: execPath, arguments: arguments)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    box.start(continuation: continuation)
                }
            } onCancel: {
                box.cancel()
            }
        }
    }
}

private extension SessionRecapGenerator {
    struct AgyRoutingContext {
        let availableModels: [RecapModelOption]
        let quotas: [QuotaBucket]
        let cooldownStore: SessionRecapModelCooldownStore
        var respectGlobalBackoff: Bool = true
        var acquirePolicy: AgySubprocessAcquirePolicy = .wait
    }

    static func executePrompt(
        _ prompt: String,
        preferences: SessionRecapPreferences,
        apiKey: String,
        routing: AgyRoutingContext
    ) async throws -> SessionRecapGenerationResult {
        switch preferences.engineMode {
        case .localOnly:
            throw SessionRecapError.localOnlyModeEnabled
        case .antigravityCLI:
            return try await SessionRecapModelOrchestrator.executeAgyWithFallback(
                preferredModelId: preferences.agyModel,
                availableModels: routing.availableModels,
                quotas: routing.quotas,
                autoFallbackEnabled: preferences.agyAutoFallbackEnabled,
                cooldownStore: routing.cooldownStore,
                respectGlobalBackoff: routing.respectGlobalBackoff
            ) { candidateModel in
                try await runAgyProcess(
                    configuredPath: preferences.agyCLIPath,
                    prompt: prompt,
                    model: candidateModel,
                    acquirePolicy: routing.acquirePolicy
                )
            }
        case .openAICompatible:
            let summary = try await callOpenAICompatible(prompt: prompt, preferences: preferences, apiKey: apiKey)
            let model = preferences.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return SessionRecapGenerationResult(summary: summary, engineLabel: "api:\(model)", usedModelId: model)
        }
    }

    static func runAgyProcess(
        configuredPath: String,
        prompt: String,
        model: String,
        acquirePolicy: AgySubprocessAcquirePolicy = .wait
    ) async throws -> String {
        try await runAgySubprocess(
            configuredPath: configuredPath,
            arguments: buildAgyArguments(prompt: prompt, model: model),
            acquirePolicy: acquirePolicy
        )
    }

    static func callOpenAICompatible(
        prompt: String,
        preferences: SessionRecapPreferences,
        apiKey: String
    ) async throws -> String {
        let rawBase = preferences.openAIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawBase.isEmpty else { throw SessionRecapError.missingBaseURL }
        guard let endpoint = normalizeOpenAIChatCompletionsURL(rawBase) else {
            throw SessionRecapError.invalidBaseURL
        }
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { throw SessionRecapError.missingAPIKey }
        let model = preferences.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw SessionRecapError.missingModel }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 15.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: makeOpenAIRequestBody(model: model, prompt: prompt)
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            let bodyPreview = String(data: data.prefix(160), encoding: .utf8) ?? ""
            throw SessionRecapError.networkFailure("HTTP \(http.statusCode) \(bodyPreview)")
        }
        guard let content = parseOpenAIContent(from: data) else {
            throw SessionRecapError.emptyResponse
        }
        let cleaned = sanitizeRecapOutput(content)
        guard !cleaned.isEmpty else { throw SessionRecapError.emptyResponse }
        return cleaned
    }

    static func makeOpenAIRequestBody(model: String, prompt: String) -> [String: Any] {
        [
            "model": model,
            "temperature": 0.2,
            "max_tokens": 180,
            "messages": [
                ["role": "system", "content": "你是一个简练准确的技术会话助手，只输出纯文本总结。"],
                ["role": "user", "content": prompt],
            ],
        ]
    }

    static func parseOpenAIContent(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let firstChoice = choices.first,
              let message = firstChoice["message"] as? [String: Any] else {
            return nil
        }
        if let text = message["content"] as? String {
            return text
        }
        if let parts = message["content"] as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String }.joined(separator: " ")
        }
        return nil
    }
}
