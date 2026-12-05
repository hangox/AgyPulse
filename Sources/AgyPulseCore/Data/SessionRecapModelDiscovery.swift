import Foundation

/// 设置页 Recap 模型下拉菜单与列表缓存使用的统一模型选项
public struct RecapModelOption: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var displayName: String

    public init(id: String, displayName: String) {
        let trimmedId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = trimmedId
        self.displayName = trimmedName.isEmpty ? trimmedId : trimmedName
    }
}

/// `agy models` 模型列表本地持久化缓存仓（存储于 UserDefaults）
public final class SessionRecapModelCacheStore: Sendable {
    public static let defaultAgyModelsKey = "agypulse.recap.agyModels.v1"

    nonisolated(unsafe) private let userDefaults: UserDefaults
    public let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = SessionRecapModelCacheStore.defaultAgyModelsKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    /// 读取已缓存的 `agy` 可用模型选项列表
    public func loadAgyModels() -> [RecapModelOption] {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([RecapModelOption].self, from: data) else {
            return []
        }
        return SessionRecapModelDiscovery.deduplicateModels(decoded)
    }

    /// 保存最新拉取的 `agy` 可用模型选项列表
    public func saveAgyModels(_ models: [RecapModelOption]) {
        let cleaned = SessionRecapModelDiscovery.deduplicateModels(models)
        guard !cleaned.isEmpty, let data = try? JSONEncoder().encode(cleaned) else { return }
        userDefaults.set(data, forKey: storageKey)
    }

    /// 清空已缓存的 `agy` 模型列表
    public func clearAgyModels() {
        userDefaults.removeObject(forKey: storageKey)
    }
}

/// 本机 OpenAI 兼容本地模型服务常用预设（Ollama / LM Studio / MLX / llama-server）
public struct LocalOpenAIEndpointPreset: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let baseURL: String

    public init(id: String, name: String, baseURL: String) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
    }

    /// 常见本地 OpenAI 兼容端点预设列表
    public static let allPresets: [LocalOpenAIEndpointPreset] = [
        LocalOpenAIEndpointPreset(id: "ollama", name: "Ollama (11434)", baseURL: "http://127.0.0.1:11434/v1"),
        LocalOpenAIEndpointPreset(id: "lmstudio", name: "LM Studio (1234)", baseURL: "http://127.0.0.1:1234/v1"),
        LocalOpenAIEndpointPreset(id: "mlx", name: "MLX / llama-server (8080)", baseURL: "http://127.0.0.1:8080/v1"),
    ]
}

/// 本地 OpenAI 兼容服务探测命中结果
public struct LocalOpenAIProbeResult: Equatable, Sendable {
    public let preset: LocalOpenAIEndpointPreset
    public let models: [RecapModelOption]

    public init(preset: LocalOpenAIEndpointPreset, models: [RecapModelOption]) {
        self.preset = preset
        self.models = models
    }
}

/// 静态会话回顾（Recap）可用模型发现、输出解析与端点规范化服务
public enum SessionRecapModelDiscovery {
    /// 内置通用兜底 `agy` 模型清单（冷启动未缓存或离线时提供基础选项；联网后由 `agy models` 自动刷新真实目录）
    public static let builtinAgyModels: [RecapModelOption] = [
        RecapModelOption(id: "gemini-2.5-flash-low", displayName: "Gemini 2.5 Flash (Low)"),
        RecapModelOption(id: "gemini-2.5-flash-medium", displayName: "Gemini 2.5 Flash (Medium)"),
        RecapModelOption(id: "gemini-2.5-flash-high", displayName: "Gemini 2.5 Flash (High)"),
        RecapModelOption(id: "gemini-2.5-pro-low", displayName: "Gemini 2.5 Pro (Low)"),
        RecapModelOption(id: "gpt-oss-120b-medium", displayName: "GPT-OSS 120B (Medium)"),
        RecapModelOption(id: "gemini-2.5-pro-medium", displayName: "Gemini 2.5 Pro (Medium)"),
        RecapModelOption(id: "gemini-2.5-pro-high", displayName: "Gemini 2.5 Pro (High)"),
        RecapModelOption(id: "claude-sonnet-4-low", displayName: "Claude Sonnet 4 (Low)"),
        RecapModelOption(id: "claude-sonnet-4-medium", displayName: "Claude Sonnet 4 (Medium)"),
        RecapModelOption(id: "claude-sonnet-4-high", displayName: "Claude Sonnet 4 (High)"),
        RecapModelOption(id: "claude-opus-4-low", displayName: "Claude Opus 4 (Low)"),
        RecapModelOption(id: "claude-opus-4-medium", displayName: "Claude Opus 4 (Medium)"),
        RecapModelOption(id: "claude-opus-4-high", displayName: "Claude Opus 4 (High)"),
        RecapModelOption(id: "gemini-pro-orchestrator", displayName: "Orchestrator (Pro)"),
    ]

    /// 生成最终展示在 `Picker` 中的 `agy` 模型列表（按经济梯队排序并无损保留历史未知模型 ID）
    public static func resolvedAgyModels(
        cached: [RecapModelOption],
        selectedModelId: String
    ) -> [RecapModelOption] {
        var options = SessionRecapModelOrchestrator.sortModelsForDisplay(
            cached.isEmpty ? builtinAgyModels : cached
        )
        let trimmed = selectedModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveSelected = trimmed.isEmpty ? SessionRecapPreferences.defaultAgyModel : trimmed
        if !options.contains(where: { $0.id == effectiveSelected }) {
            options.append(RecapModelOption(id: effectiveSelected, displayName: effectiveSelected))
        }
        return options
    }

    /// 解析 `agy models` 标准输出（兼容 Tab 分隔、双空格对齐与终端 spinner/ANSI 转义残留）
    public static func parseAgyModelsOutput(_ rawOutput: String) -> [RecapModelOption] {
        let normalizedNewlines = rawOutput
            .replacingOccurrences(of: "\r\n", with: "\n")
        var parsed: [RecapModelOption] = []
        for rawLine in normalizedNewlines.components(separatedBy: "\n") {
            let line = cleanTerminalLine(rawLine)
            guard !line.isEmpty, let option = parseSingleAgyModelLine(line) else {
                continue
            }
            parsed.append(option)
        }
        return deduplicateModels(parsed)
    }

    /// 规范化 OpenAI 兼容接口的模型列表 URL（自动补齐或改写为 `/models`）
    public static func normalizeOpenAIModelsURL(_ rawBaseURL: String) -> URL? {
        guard let (clean, url) = SessionRecapGenerator.parseValidatedHTTPBaseURL(rawBaseURL) else {
            return nil
        }
        let lowerPath = url.path.lowercased()
        if lowerPath.hasSuffix("/models") {
            return url
        }
        let completionsSuffix = "/chat/completions"
        if lowerPath.hasSuffix(completionsSuffix) {
            let stripped = String(clean.dropLast(completionsSuffix.count))
            return URL(string: "\(stripped)/models")
        }
        if lowerPath.hasSuffix("/v1") || lowerPath.hasSuffix("/v1beta") {
            return URL(string: "\(clean)/models")
        }
        return URL(string: "\(clean)/v1/models")
    }

    /// 解析 OpenAI 兼容 `/models` 接口响应 JSON，按模型 ID 排序并去重
    public static func parseOpenAIModelsResponse(_ data: Data) -> [RecapModelOption] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        let rawItems: [Any]
        if let dict = root as? [String: Any] {
            if let dataList = dict["data"] as? [Any] {
                rawItems = dataList
            } else if let modelsList = dict["models"] as? [Any] {
                rawItems = modelsList
            } else {
                return []
            }
        } else if let array = root as? [Any] {
            rawItems = array
        } else {
            return []
        }

        var options: [RecapModelOption] = []
        for item in rawItems {
            if let str = item as? String {
                let cleanId = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanId.isEmpty {
                    options.append(RecapModelOption(id: cleanId, displayName: cleanId))
                }
            } else if let dict = item as? [String: Any] {
                let rawId = (dict["id"] as? String) ?? (dict["model"] as? String) ?? ""
                let cleanId = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanId.isEmpty {
                    options.append(RecapModelOption(id: cleanId, displayName: cleanId))
                }
            }
        }
        return deduplicateModels(options).sorted {
            $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending
        }
    }

    /// 异步执行本机 `agy models` 并解析可用模型清单（带超时保护）
    public static func fetchAgyModels(
        configuredPath: String,
        timeoutSec: TimeInterval = 12.0
    ) async throws -> [RecapModelOption] {
        let clampedTimeout = max(1.0, timeoutSec)
        let raw = try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await SessionRecapGenerator.runAgySubprocess(
                    configuredPath: configuredPath,
                    arguments: ["--log-file", "/dev/null", "models"]
                )
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(clampedTimeout * 1_000_000_000))
                throw SessionRecapError.agyExecutionFailed(L10n.tr("获取模型列表超时", en: "Timed out fetching model list"))
            }
            guard let first = try await group.next() else {
                throw SessionRecapError.emptyResponse
            }
            group.cancelAll()
            return first
        }
        let models = parseAgyModelsOutput(raw)
        guard !models.isEmpty else {
            throw SessionRecapError.emptyResponse
        }
        return models
    }

    /// 异步请求 OpenAI 兼容 `/models` 接口获取可用模型列表（API Key 留空时也兼容本地无鉴权服务）
    public static func fetchOpenAIModels(
        baseURL: String,
        apiKey: String,
        urlSession: URLSession = .shared,
        timeoutSec: TimeInterval = 10.0
    ) async throws -> [RecapModelOption] {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty else { throw SessionRecapError.missingBaseURL }
        guard let endpoint = normalizeOpenAIModelsURL(trimmedBase) else {
            throw SessionRecapError.invalidBaseURL
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = max(1.0, timeoutSec)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty {
            request.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await urlSession.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw SessionRecapError.networkFailure("HTTP \(http.statusCode)")
        }
        let models = parseOpenAIModelsResponse(data)
        guard !models.isEmpty else {
            throw SessionRecapError.emptyResponse
        }
        return models
    }

    /// 依次探测常见本地模型服务端口（Ollama / LM Studio / MLX），返回首个在线且包含可用模型的服务
    public static func probeLocalOpenAIService(
        presets: [LocalOpenAIEndpointPreset] = LocalOpenAIEndpointPreset.allPresets,
        urlSession: URLSession = .shared,
        timeoutSec: TimeInterval = 1.5
    ) async -> LocalOpenAIProbeResult? {
        for preset in presets {
            guard !Task.isCancelled else { return nil }
            if let models = try? await fetchOpenAIModels(
                baseURL: preset.baseURL,
                apiKey: "",
                urlSession: urlSession,
                timeoutSec: timeoutSec
            ), !models.isEmpty {
                return LocalOpenAIProbeResult(preset: preset, models: models)
            }
        }
        return nil
    }
}

extension SessionRecapModelDiscovery {
    static func deduplicateModels(_ items: [RecapModelOption]) -> [RecapModelOption] {
        var seen = Set<String>()
        var result: [RecapModelOption] = []
        for item in items where !item.id.isEmpty {
            if seen.insert(item.id).inserted {
                result.append(item)
            }
        }
        return result
    }
}

private extension SessionRecapModelDiscovery {
    static func cleanTerminalLine(_ rawLine: String) -> String {
        let crSegments = rawLine.split(separator: "\r", omittingEmptySubsequences: true)
        let activeSegment = crSegments.last.map(String.init) ?? rawLine
        let withoutAnsi = activeSegment.replacingOccurrences(
            of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]",
            with: "",
            options: .regularExpression
        )
        return withoutAnsi.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseSingleAgyModelLine(_ line: String) -> RecapModelOption? {
        let modelId: String
        let displayName: String

        if line.contains("\t") {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            modelId = String(columns[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            displayName = columns.dropFirst()
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        } else if let range = line.range(of: #"\s{2,}"#, options: .regularExpression) {
            modelId = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            displayName = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            return nil
        }

        guard isValidAgyModelId(modelId) else { return nil }
        return RecapModelOption(id: modelId, displayName: displayName)
    }

    static func isValidAgyModelId(_ id: String) -> Bool {
        guard !id.isEmpty,
              !id.contains(":"),
              id.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return false
        }
        let lower = id.lowercased()
        let ignoredPrefixes = ["usage", "error", "flags", "fetching", "available"]
        return !ignoredPrefixes.contains { lower.hasPrefix($0) }
    }
}
