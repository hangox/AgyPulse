import Foundation

internal extension SessionRecapGenerator {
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
        let systemPrompt = L10n.tr(
            "你是一个简练准确的技术会话助手，只输出纯文本总结。",
            en: "You are a concise, accurate technical session assistant. Output plain text summaries only."
        )
        return [
            "model": model,
            "temperature": 0.2,
            "max_tokens": 180,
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
