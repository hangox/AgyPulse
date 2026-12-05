import Foundation

public extension SessionRecapGenerator {
    /// 判断目标 URL 是否为本机环回、`.local` 或局域网/Tailscale 内网地址（允许免 API Key 直连）
    static func isLocalOrPrivateNetworkEndpoint(_ url: URL) -> Bool {
        guard let rawHost = url.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawHost.isEmpty else {
            return false
        }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host == "::1" || host == "0.0.0.0" || host.hasSuffix(".local") {
            return true
        }
        let octets = host.split(separator: ".").compactMap { UInt8($0) }
        guard octets.count == 4, host.split(separator: ".").count == 4 else {
            return false
        }
        let (first, second) = (octets[0], octets[1])
        return first == 127
            || first == 10
            || (first == 172 && (16 ... 31).contains(second))
            || (first == 192 && second == 168)
            || (first == 100 && (64 ... 127).contains(second))
    }
}

internal extension SessionRecapGenerator {
    static func callOpenAICompatible(
        prompt: String,
        preferences: SessionRecapPreferences,
        apiKey: String,
        urlSession: URLSession = .shared
    ) async throws -> String {
        let rawBase = preferences.openAIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawBase.isEmpty else { throw SessionRecapError.missingBaseURL }
        guard let endpoint = normalizeOpenAIChatCompletionsURL(rawBase) else {
            throw SessionRecapError.invalidBaseURL
        }
        let isLocal = isLocalOrPrivateNetworkEndpoint(endpoint)
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty || isLocal else { throw SessionRecapError.missingAPIKey }
        let model = preferences.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw SessionRecapError.missingModel }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = isLocal ? 30.0 : 15.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !cleanKey.isEmpty {
            request.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(
            withJSONObject: makeOpenAIRequestBody(model: model, prompt: prompt)
        )

        let (data, response) = try await urlSession.data(for: request)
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

    static func stripThinkTags(_ raw: String) -> String {
        var result = raw.replacingOccurrences(
            of: #"(?is)<think>.*?</think>"#,
            with: "",
            options: .regularExpression
        )
        if let openRange = result.range(of: "<think>", options: [.caseInsensitive]) {
            let prefix = result[..<openRange.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty {
                result = String(prefix)
            } else {
                result.removeSubrange(openRange)
            }
        }
        return result
    }

    static func makeOpenAIRequestBody(model: String, prompt: String) -> [String: Any] {
        let systemPrompt = L10n.tr(
            "你是一个简练准确的技术会话助手，只输出纯文本总结。",
            en: "You are a concise, accurate technical session assistant. Output plain text summaries only."
        )
        return [
            "model": model,
            "temperature": 0.2,
            "max_tokens": 320,
            "messages": [
                ["role": "system", "content": systemPrompt],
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
