import Foundation
import os

/// 静态会话 Recap 生成过程错误（全中文提示，便于设置页连通测试展示）
public enum SessionRecapError: Error, LocalizedError, Equatable, Sendable {
    case localOnlyModeEnabled
    case agyExecutableNotFound
    case agyTimedOut
    case agyBusySkipped
    case agyExecutionFailed(String)
    case codexExecutableNotFound
    case codexTimedOut
    case codexExecutionFailed(String)
    case missingBaseURL
    case invalidBaseURL
    case missingAPIKey
    case missingModel
    case networkFailure(String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .localOnlyModeEnabled:
            return L10n.tr("当前为仅本地模式，无需联网总结", en: "Local-only mode is enabled; cloud summarization skipped")
        case .agyExecutableNotFound:
            return L10n.tr(
                "未找到 agy CLI，请在设置中检查可执行文件路径",
                en: "agy CLI not found; check executable path in Settings"
            )
        case .agyTimedOut:
            return L10n.tr(
                "agy CLI 响应超时（可能受本机 MCP 服务启动阻塞影响）",
                en: "agy CLI timed out (possibly blocked by local MCP server startup)"
            )
        case .agyBusySkipped:
            return L10n.tr(
                "已有 agy 任务正在运行，已跳过后台排队",
                en: "An agy task is already running; background queue skipped"
            )
        case .agyExecutionFailed(let detail):
            return detail.isEmpty
                ? L10n.tr("agy CLI 调用失败", en: "agy CLI execution failed")
                : L10n.tr("agy CLI 调用失败：\(detail)", en: "agy CLI failed: \(detail)")
        case .codexExecutableNotFound:
            return L10n.tr(
                "未找到 codex CLI，请在设置中检查可执行文件路径",
                en: "codex CLI not found; check executable path in Settings"
            )
        case .codexTimedOut:
            return L10n.tr(
                "codex CLI 响应超时，请检查网络连通性",
                en: "codex CLI timed out; check network connectivity"
            )
        case .codexExecutionFailed(let detail):
            return detail.isEmpty
                ? L10n.tr("codex CLI 调用失败", en: "codex CLI execution failed")
                : L10n.tr("codex CLI 调用失败：\(detail)", en: "codex CLI failed: \(detail)")
        case .missingBaseURL:
            return L10n.tr("请填写 OpenAI 兼容接口 Base URL", en: "Please enter an OpenAI-compatible Base URL")
        case .invalidBaseURL:
            return L10n.tr("Base URL 格式无效", en: "Invalid Base URL format")
        case .missingAPIKey:
            return L10n.tr("请填写 API Key", en: "Please enter your API Key")
        case .missingModel:
            return L10n.tr("请填写模型名称", en: "Please enter a model name")
        case .networkFailure(let detail):
            return L10n.tr("请求失败：\(detail)", en: "Request failed: \(detail)")
        case .emptyResponse:
            return L10n.tr("模型未返回有效文本摘要", en: "The model returned no valid summary text")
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

    /// 构造调用 `agy` 摘要生成时的标准命令行参数（启用 JSON 输出便于用后即删，并关闭日志落盘）
    public static func buildAgyArguments(prompt: String, model: String) -> [String] {
        var args = ["-p", prompt, "--model", model]
        if !modelHasExplicitEffortSuffix(model) {
            args.append(contentsOf: ["--effort", "low"])
        }
        args.append(contentsOf: [
            "--disable-slash-commands",
            "--settings", #"{"notifications":false,"statusLine":{"enabled":false}}"#,
            "--output-format", "json",
            "--log-file", "/dev/null",
            "--print-timeout", "25s",
        ])
        return args
    }

    /// 解析 `agy -p --output-format json` 的输出，提取正文与待清理的临时 `conversation_id`（非 JSON 时回退原文本）
    public static func parseAgyPrintJSONOutput(_ raw: String) -> (text: String, conversationId: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (raw, nil) }

        if let parsed = decodeAgyPrintJSONLine(trimmed) {
            return parsed
        }
        for line in trimmed.components(separatedBy: .newlines).reversed() {
            let candidate = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard candidate.hasPrefix("{"), candidate.hasSuffix("}"),
                  let parsed = decodeAgyPrintJSONLine(candidate) else {
                continue
            }
            return parsed
        }
        return (raw, nil)
    }

    private static func decodeAgyPrintJSONLine(_ jsonLine: String) -> (text: String, conversationId: String?)? {
        guard let data = jsonLine.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let convId = (obj["conversation_id"] as? String ?? obj["session_id"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedConvId = (convId?.isEmpty == false) ? convId : nil
        let body = (obj["response"] as? String)
            ?? (obj["result"] as? String)
            ?? (obj["text"] as? String)
            ?? ""
        return (body, normalizedConvId)
    }

    /// 清洗模型返回正文：剥离思考标签、Markdown 标记与常见前缀并限长 120 字符
    public static func sanitizeRecapOutput(_ raw: String) -> String {
        let stripped = stripThinkTags(raw)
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
        acquirePolicy: AgySubprocessAcquirePolicy = .wait,
        availableCodexModels: [RecapModelOption] = []
    ) async throws -> SessionRecapGenerationResult {
        let prompt = SessionRecapContextExtractor.buildPrompt(from: context)
        return try await executePrompt(
            prompt,
            preferences: preferences,
            apiKey: apiKey,
            routing: AgyRoutingContext(
                availableModels: availableAgyModels,
                availableCodexModels: availableCodexModels,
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
        cooldownStore: SessionRecapModelCooldownStore = .shared,
        availableCodexModels: [RecapModelOption] = []
    ) async -> Result<String, SessionRecapError> {
        let start = DispatchTime.now().uptimeNanoseconds
        cooldownStore.clearGlobalAgyBackoff()
        do {
            let result = try await executePrompt(
                L10n.tr("仅回复两个汉字：正常", en: "Reply with only one word: OK"),
                preferences: preferences,
                apiKey: apiKey,
                routing: AgyRoutingContext(
                    availableModels: availableAgyModels,
                    availableCodexModels: availableCodexModels,
                    quotas: quotas,
                    cooldownStore: cooldownStore,
                    respectGlobalBackoff: false
                )
            )
            let elapsedSec = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000.0
            if preferences.engineMode == .antigravityCLI || preferences.engineMode == .codexCLI {
                if result.fallbackFromModelId != nil {
                    let fmt = L10n.tr("连接正常（已退备至 %@，%.1fs）", en: "Connected (fallback to %@, %.1fs)")
                    return .success(String(format: fmt, result.usedModelId, elapsedSec))
                }
                let fmt = L10n.tr("连接正常（%.1fs · %@）", en: "Connected (%.1fs · %@)")
                return .success(String(format: fmt, elapsedSec, result.usedModelId))
            }
            return .success(String(format: L10n.tr("连接正常（%.1fs）", en: "Connected (%.1fs)"), elapsedSec))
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
    /// 静默清理 Recap / 探测生成的一次性临时会话（不占用并发闸门，失败静默忽略）
    internal static func cleanupAgyConversationIfNeeded(
        configuredPath: String,
        conversationId: String?
    ) async {
        let cleanId = conversationId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard ConversationSQLiteReader.isValidConversationId(cleanId),
              let execPath = resolveAgyExecutablePath(configuredPath: configuredPath) else {
            return
        }
        let box = AgyProcessRunnerBox(
            executablePath: execPath,
            arguments: ["--log-file", "/dev/null", "conversations", "clean", "--yes", cleanId],
            hardTimeoutSec: 5.0
        )
        _ = try? await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                box.start(continuation: continuation)
            }
        } onCancel: {
            box.cancel()
        }
    }
}

private extension SessionRecapGenerator {
    struct AgyRoutingContext {
        let availableModels: [RecapModelOption]
        var availableCodexModels: [RecapModelOption] = []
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
        case .codexCLI:
            return try await SessionRecapCodexSupport.execute(
                prompt: prompt,
                preferences: preferences,
                availableModels: routing.availableCodexModels,
                acquirePolicy: routing.acquirePolicy
            )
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
        let rawOutput = try await runAgySubprocess(
            configuredPath: configuredPath,
            arguments: buildAgyArguments(prompt: prompt, model: model),
            acquirePolicy: acquirePolicy
        )
        let parsed = parseAgyPrintJSONOutput(rawOutput)
        if let conversationId = parsed.conversationId {
            Task.detached(priority: .utility) {
                await cleanupAgyConversationIfNeeded(
                    configuredPath: configuredPath,
                    conversationId: conversationId
                )
            }
        }
        return parsed.text
    }
}
