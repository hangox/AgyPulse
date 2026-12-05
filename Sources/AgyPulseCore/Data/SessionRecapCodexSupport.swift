import Foundation

/// `codex exec --json` 的结构化解析结果
public struct CodexExecJSONLParsedOutput: Equatable, Sendable {
    public let text: String
    public let inputTokens: Int?
    public let outputTokens: Int?

    public init(text: String, inputTokens: Int? = nil, outputTokens: Int? = nil) {
        self.text = text
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }
}

/// Codex CLI (`codex`) 非交互静态会话回顾支撑模块（免 Key 独立配额，动态低成本选型）
public enum SessionRecapCodexSupport {
    /// 内置兜底 Codex 轻量模型 ID（真实目录由 `~/.codex/models_cache.json` 动态刷新）
    public static let defaultCodexModel = "gpt-5.1-codex-mini"

    /// Codex 单次无痕推理硬超时阈值（兼容本机 WebSocket 回退 HTTPS 的最坏耗时）
    public static let codexHardTimeoutSec: TimeInterval = 40.0

    /// 离线或未找到本地 `models_cache.json` 时的通用公开兜底清单（按从低到高经济顺序排列）
    public static let builtinCodexModels: [RecapModelOption] = [
        RecapModelOption(id: "gpt-5.1-codex-mini", displayName: "GPT-5.1 Codex Mini"),
        RecapModelOption(id: "gpt-5.4-mini", displayName: "GPT-5.4 Mini"),
        RecapModelOption(id: "o4-mini", displayName: "o4-mini"),
        RecapModelOption(id: "gpt-5.3-codex", displayName: "GPT-5.3 Codex"),
    ]

    /// 解析本机可用的 `codex` 可执行文件路径（优先用户填写，其次常见全局目录与最新 nvm Node bin）
    public static func resolveCodexExecutablePath(
        configuredPath: String,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        environmentPath: String = ProcessInfo.processInfo.environment["PATH"] ?? ""
    ) -> String? {
        let trimmed = configuredPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let fm = FileManager.default
        if !trimmed.isEmpty {
            let expanded = (trimmed as NSString).expandingTildeInPath
            return fm.isExecutableFile(atPath: expanded) ? expanded : nil
        }
        return candidateExecutablePaths(homeDirectory: homeDirectory, environmentPath: environmentPath)
            .first { fm.isExecutableFile(atPath: $0) }
    }

    /// 读取本机 `~/.codex/models_cache.json` 并按经济成本由低到高返回可用模型清单
    public static func loadLocalCodexModels(
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> [RecapModelOption] {
        let cacheURL = URL(fileURLWithPath: homeDirectory)
            .appendingPathComponent(".codex/models_cache.json", isDirectory: false)
        guard let data = try? Data(contentsOf: cacheURL) else {
            return []
        }
        return parseModelsCacheData(data)
    }

    /// 解析 Codex `models_cache.json` 数据：过滤隐藏/辅助模型，按语义成本排序并去重
    public static func parseModelsCacheData(_ data: Data) -> [RecapModelOption] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawModels = root["models"] as? [[String: Any]] else {
            return []
        }
        var entries: [CodexCacheModelEntry] = []
        var seenIds = Set<String>()
        for (index, item) in rawModels.enumerated() {
            guard let entry = parseSingleCacheEntry(item, index: index),
                  seenIds.insert(entry.option.id).inserted else {
                continue
            }
            entries.append(entry)
        }
        return entries.sorted { lhs, rhs in
            if lhs.costRank != rhs.costRank { return lhs.costRank < rhs.costRank }
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return lhs.originalIndex < rhs.originalIndex
        }.map(\.option)
    }

    /// 生成供设置页下拉菜单展示的 Codex 模型清单（本地缓存优先，空列表回退内置兜底并保留历史选定值）
    public static func resolvedCodexModels(
        cached: [RecapModelOption],
        selectedModelId: String
    ) -> [RecapModelOption] {
        var options = SessionRecapModelDiscovery.deduplicateModels(cached.isEmpty ? builtinCodexModels : cached)
        let trimmed = selectedModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveSelected = trimmed.isEmpty ? (options.first?.id ?? defaultCodexModel) : trimmed
        if !options.contains(where: { $0.id == effectiveSelected }) {
            options.append(RecapModelOption(id: effectiveSelected, displayName: effectiveSelected))
        }
        return options
    }

    /// 返回当前列表中最经济的推荐 Codex 模型 ID（默认取成本排序首位）
    public static func recommendedLowestCostModelId(in models: [RecapModelOption]) -> String? {
        models.first?.id
    }

    /// 根据当前可用列表解析实际执行模型（若空选或已下架则自动回退到最经济可用模型）
    public static func resolveExecutionModel(
        preferredModelId: String,
        availableModels: [RecapModelOption]
    ) -> String {
        let trimmed = preferredModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        if availableModels.isEmpty {
            return trimmed.isEmpty ? defaultCodexModel : trimmed
        }
        if !trimmed.isEmpty, availableModels.contains(where: { $0.id == trimmed }) {
            return trimmed
        }
        return availableModels.first?.id ?? (trimmed.isEmpty ? defaultCodexModel : trimmed)
    }

    /// 构造 `codex exec` 无痕低思考执行参数（禁用会话落盘、禁用本地配置干扰、限定空目录只读沙盒）
    public static func buildCodexArguments(
        prompt: String,
        model: String,
        workingDirectory: String
    ) -> [String] {
        [
            "exec",
            "--ephemeral",
            "--skip-git-repo-check",
            "--ignore-user-config",
            "-C", workingDirectory,
            "-s", "read-only",
            "-m", model,
            "-c", #"model_reasoning_effort="low""#,
            "--json",
            prompt,
        ]
    }

    /// 解析 `codex exec --json` 的 JSONL 输出，提取最终文本响应与 token 用量（忽略连接告警杂音）
    public static func parseCodexExecJSONLOutput(_ raw: String) -> CodexExecJSONLParsedOutput {
        var lastMessage = ""
        var inputTokens: Int?
        var outputTokens: Int?
        var sawJSONEvent = false

        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("{"), line.hasSuffix("}"),
                  let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let eventType = obj["type"] as? String else {
                continue
            }
            sawJSONEvent = true
            if eventType == "item.completed",
               let item = obj["item"] as? [String: Any],
               (item["type"] as? String) == "agent_message",
               let text = item["text"] as? String,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lastMessage = text
            } else if eventType == "turn.completed",
                      let usage = obj["usage"] as? [String: Any] {
                inputTokens = (usage["input_tokens"] as? NSNumber)?.intValue ?? inputTokens
                outputTokens = (usage["output_tokens"] as? NSNumber)?.intValue ?? outputTokens
            }
        }

        if lastMessage.isEmpty, !sawJSONEvent {
            return CodexExecJSONLParsedOutput(text: raw, inputTokens: inputTokens, outputTokens: outputTokens)
        }
        return CodexExecJSONLParsedOutput(text: lastMessage, inputTokens: inputTokens, outputTokens: outputTokens)
    }

    /// 在全局子进程闸门控制下执行一次 `codex exec` 总结并返回规范化结果
    public static func execute(
        prompt: String,
        preferences: SessionRecapPreferences,
        availableModels: [RecapModelOption],
        acquirePolicy: AgySubprocessAcquirePolicy = .wait,
        gate: AgySubprocessConcurrencyGate = .shared
    ) async throws -> SessionRecapGenerationResult {
        guard let execPath = resolveCodexExecutablePath(configuredPath: preferences.codexCLIPath) else {
            throw SessionRecapError.codexExecutableNotFound
        }
        let effectiveModels = availableModels.isEmpty ? loadLocalCodexModels() : availableModels
        let trimmedPreferred = preferences.codexModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveModel = resolveExecutionModel(preferredModelId: trimmedPreferred, availableModels: effectiveModels)
        let workingDir = ensureEmptyWorkingDirectory()
        let arguments = buildCodexArguments(prompt: prompt, model: effectiveModel, workingDirectory: workingDir)

        let rawOutput = try await runCodexProcess(
            executablePath: execPath,
            arguments: arguments,
            workingDirectory: workingDir,
            acquirePolicy: acquirePolicy,
            gate: gate
        )
        let parsed = parseCodexExecJSONLOutput(rawOutput)
        let cleaned = SessionRecapGenerator.sanitizeRecapOutput(parsed.text)
        guard !cleaned.isEmpty else { throw SessionRecapError.emptyResponse }

        let didFallback = !trimmedPreferred.isEmpty && effectiveModel != trimmedPreferred
        let retiredPrimary = (didFallback && !effectiveModels.isEmpty) ? trimmedPreferred : nil
        return SessionRecapGenerationResult(
            summary: cleaned,
            engineLabel: "codex:\(effectiveModel)",
            usedModelId: effectiveModel,
            fallbackFromModelId: didFallback ? trimmedPreferred : nil,
            fallbackReason: didFallback ? L10n.tr("原模型已不可用", en: "Model unavailable") : nil,
            retiredPrimaryModelId: retiredPrimary
        )
    }
}

private extension SessionRecapCodexSupport {
    struct CodexCacheModelEntry {
        let option: RecapModelOption
        let costRank: Int
        let priority: Int
        let originalIndex: Int
    }

    static func candidateExecutablePaths(homeDirectory: String, environmentPath: String) -> [String] {
        var candidates = [
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "\(homeDirectory)/.local/bin/codex",
            "\(homeDirectory)/.npm-global/bin/codex",
            "\(homeDirectory)/.volta/bin/codex",
            "\(homeDirectory)/.asdf/shims/codex",
            "\(homeDirectory)/.fnm/current/bin/codex",
        ]
        candidates.append(contentsOf: nvmNodeCodexCandidates(homeDirectory: homeDirectory))
        for dir in environmentPath.split(separator: ":").map(String.init) where !dir.isEmpty {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent("codex").path
            if !candidates.contains(candidate) {
                candidates.append(candidate)
            }
        }
        return candidates
    }

    static func nvmNodeCodexCandidates(homeDirectory: String) -> [String] {
        let nvmRoot = URL(fileURLWithPath: homeDirectory).appendingPathComponent(".nvm/versions/node", isDirectory: true)
        guard let versions = try? FileManager.default.contentsOfDirectory(atPath: nvmRoot.path) else {
            return []
        }
        return versions
            .sorted { compareSemverDescending($0, $1) }
            .map { nvmRoot.appendingPathComponent($0).appendingPathComponent("bin/codex").path }
    }

    static func compareSemverDescending(_ lhs: String, _ rhs: String) -> Bool {
        let lParts = parseSemverComponents(lhs)
        let rParts = parseSemverComponents(rhs)
        for index in 0 ..< max(lParts.count, rParts.count) {
            let lVal = index < lParts.count ? lParts[index] : 0
            let rVal = index < rParts.count ? rParts[index] : 0
            if lVal != rVal { return lVal > rVal }
        }
        return lhs > rhs
    }

    static func parseSemverComponents(_ raw: String) -> [Int] {
        let stripped = raw.hasPrefix("v") || raw.hasPrefix("V") ? String(raw.dropFirst()) : raw
        return stripped.split(separator: ".").map { Int($0) ?? 0 }
    }

    static func parseSingleCacheEntry(_ item: [String: Any], index: Int) -> CodexCacheModelEntry? {
        guard let rawSlug = item["slug"] as? String else { return nil }
        let slug = rawSlug.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !slug.isEmpty else { return nil }
        let visibility = (item["visibility"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard visibility != "hide", !slug.lowercased().contains("auto-review") else { return nil }

        let rawDisplay = (item["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let displayName = rawDisplay.isEmpty ? slug : rawDisplay
        let description = (item["description"] as? String) ?? ""
        let priority = (item["priority"] as? NSNumber)?.intValue ?? Int.max
        return CodexCacheModelEntry(
            option: RecapModelOption(id: slug, displayName: displayName),
            costRank: codexCostTierRank(slug: slug, description: description),
            priority: priority,
            originalIndex: index
        )
    }

    static func codexCostTierRank(slug: String, description: String) -> Int {
        let lowerSlug = slug.lowercased()
        let lowerDesc = description.lowercased()
        let tokens = Set(lowerSlug.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
        let legacyPenalty = (lowerDesc.contains("legacy") || lowerDesc.contains("previous generation")) ? 4 : 0

        let miniKeywords: Set<String> = ["mini", "nano", "spark", "lite", "flash"]
        if !tokens.isDisjoint(with: miniKeywords) {
            return legacyPenalty
        }
        let affordablePhrases = ["affordable", "easier tasks", "simpler tasks", "lightweight", "cheapest"]
        if affordablePhrases.contains(where: { lowerDesc.contains($0) }) {
            return 10 + legacyPenalty
        }
        let heavyTokens: Set<String> = ["max", "pro", "ultra"]
        let heavyPhrases = ["most capable", "complex coding"]
        if !tokens.isDisjoint(with: heavyTokens) || heavyPhrases.contains(where: { lowerDesc.contains($0) }) {
            return 60 + legacyPenalty
        }
        return 30 + legacyPenalty
    }

    static func ensureEmptyWorkingDirectory() -> String {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-codex-empty", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }

    static func runCodexProcess(
        executablePath: String,
        arguments: [String],
        workingDirectory: String,
        acquirePolicy: AgySubprocessAcquirePolicy,
        gate: AgySubprocessConcurrencyGate
    ) async throws -> String {
        do {
            return try await gate.withPermit(policy: acquirePolicy) {
                let box = AgyProcessRunnerBox(
                    executablePath: executablePath,
                    arguments: arguments,
                    workingDirectory: workingDirectory,
                    hardTimeoutSec: codexHardTimeoutSec
                )
                return try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { continuation in
                        box.start(continuation: continuation)
                    }
                } onCancel: {
                    box.cancel()
                }
            }
        } catch SessionRecapError.agyTimedOut {
            throw SessionRecapError.codexTimedOut
        } catch SessionRecapError.agyExecutionFailed(let detail) {
            throw SessionRecapError.codexExecutionFailed(detail)
        }
    }
}
