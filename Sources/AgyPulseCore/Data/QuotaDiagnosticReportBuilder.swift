import Foundation

/// 构造配额脱敏诊断包的输入上下文
public struct QuotaDiagnosticContext: Equatable, Sendable {
    public let appVersion: String
    public let macOSVersion: String
    public let activeModel: String
    public let showQuotaDecimals: Bool
    public let statusBarRenderedText: String
    public let userObservation: String
    public let rawPayload: QuotaRawDiagnosticPayload

    public init(
        appVersion: String,
        macOSVersion: String,
        activeModel: String,
        showQuotaDecimals: Bool,
        statusBarRenderedText: String,
        userObservation: String = "",
        rawPayload: QuotaRawDiagnosticPayload
    ) {
        self.appVersion = appVersion
        self.macOSVersion = macOSVersion
        self.activeModel = activeModel
        self.showQuotaDecimals = showQuotaDecimals
        self.statusBarRenderedText = statusBarRenderedText
        self.userObservation = userObservation
        self.rawPayload = rawPayload
    }
}

/// 生成的脱敏诊断产物：支持「AI 自动排障提 PR」与「无 AI 直接提 Issue/PR」双路径
public struct QuotaDiagnosticArtifacts: Equatable, Sendable {
    public let sanitizedJSON: String
    public let aiPRPromptMarkdown: String
    public let githubIssueURL: URL
    public let githubPRBodyMarkdown: String
    public let githubComparePRURL: URL
    public let suggestedFileName: String

    public init(
        sanitizedJSON: String,
        aiPRPromptMarkdown: String,
        githubIssueURL: URL,
        githubPRBodyMarkdown: String,
        githubComparePRURL: URL,
        suggestedFileName: String
    ) {
        self.sanitizedJSON = sanitizedJSON
        self.aiPRPromptMarkdown = aiPRPromptMarkdown
        self.githubIssueURL = githubIssueURL
        self.githubPRBodyMarkdown = githubPRBodyMarkdown
        self.githubComparePRURL = githubComparePRURL
        self.suggestedFileName = suggestedFileName
    }
}

/// 配额脱敏诊断包、AI 提 PR 提示词与 GitHub Issue/PR 链接纯逻辑生成器
public enum QuotaDiagnosticReportBuilder {
    public static let repositoryURLString = "https://github.com/hangox/AgyPulse"
    public static let newIssueBaseURLString = "https://github.com/hangox/AgyPulse/issues/new"
    public static let comparePRURLString = "https://github.com/hangox/AgyPulse/compare"
    private static let maxIssueURLCharacterLength = 6000

    /// 对文本执行二次兜底脱敏：替换 `/Users/<username>`、邮箱地址与潜在 Token 参数
    public static func sanitizeSensitiveText(_ raw: String) -> String {
        var result = raw
        let replacements: [(pattern: String, template: String)] = [
            (#"/Users/[^/\s"'`\\<>]+"#, "~"),
            (#"[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "[redacted-email]"),
            (#"(?i)("?csrfToken"?\s*[:=]\s*"?)([^"\s,}]+)"#, "$1[redacted]"),
        ]
        for rule in replacements {
            if let regex = try? NSRegularExpression(pattern: rule.pattern) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: rule.template)
            }
        }
        return result
    }

    /// 构造完整脱敏诊断 JSON、AI 提 PR 提示词及无 AI 场景直达 Issue/PR 链接
    public static func build(context: QuotaDiagnosticContext) -> QuotaDiagnosticArtifacts {
        let sanitizedObservation = sanitizeSensitiveText(
            context.userObservation.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let sanitizedStatusText = sanitizeSensitiveText(context.statusBarRenderedText)
        let bundle = EncodableDiagnosticBundle(
            appVersion: context.appVersion,
            macOSVersion: context.macOSVersion,
            activeModel: sanitizeSensitiveText(context.activeModel),
            showQuotaDecimals: context.showQuotaDecimals,
            statusBarRenderedText: sanitizedStatusText,
            userObservation: sanitizedObservation,
            rawPayload: context.rawPayload
        )
        let rawJSON = encodePrettyJSON(bundle)
        let sanitizedJSON = sanitizeSensitiveText(rawJSON)
        let aiPrompt = buildAIPRPrompt(
            observation: sanitizedObservation,
            sanitizedJSON: sanitizedJSON,
            appVersion: context.appVersion
        )
        let prBody = buildGitHubPRBody(
            observation: sanitizedObservation,
            sanitizedJSON: sanitizedJSON,
            appVersion: context.appVersion
        )
        let issueURL = buildGitHubIssueURL(
            observation: sanitizedObservation,
            sanitizedJSON: sanitizedJSON,
            appVersion: context.appVersion
        )
        let compareURL = URL(string: comparePRURLString) ?? URL(fileURLWithPath: "/")
        let fileStamp = makeCompactFileTimestamp(fromISO: context.rawPayload.capturedAtISO)

        return QuotaDiagnosticArtifacts(
            sanitizedJSON: sanitizedJSON,
            aiPRPromptMarkdown: aiPrompt,
            githubIssueURL: issueURL,
            githubPRBodyMarkdown: prBody,
            githubComparePRURL: compareURL,
            suggestedFileName: "agypulse-quota-diagnostic-\(fileStamp).json"
        )
    }
}

private extension QuotaDiagnosticReportBuilder {
    struct EncodableDiagnosticBundle: Encodable {
        let appVersion: String
        let macOSVersion: String
        let activeModel: String
        let showQuotaDecimals: Bool
        let statusBarRenderedText: String
        let userObservation: String
        let rawPayload: QuotaRawDiagnosticPayload
    }

    static func encodePrettyJSON(_ bundle: EncodableDiagnosticBundle) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(bundle),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    static func buildAIPRPrompt(
        observation: String,
        sanitizedJSON: String,
        appVersion: String
    ) -> String {
        let obsLine = observation.isEmpty
            ? "- 补充现象：（请补充官方客户端实际显示的额度或倒计时与 AgyPulse 的差异）"
            : "- 补充现象：\(observation)"
        return """
        请帮我排查并修复 AgyPulse 的配额/显示不一致问题，并在确认测试通过后向开源仓库提交 PR：
        - 开源仓库：\(repositoryURLString)
        - 软件版本：\(appVersion)
        \(obsLine)

        重点检查源码：
        - `Sources/AgyPulseCore/Data/LanguageServerDiscoveryParser.swift`
        - `Sources/AgyPulseCore/Data/LanguageServerQuotaClient+Refresh.swift`
        - `Sources/AgyPulseCore/Data/QuotaResetRegressionGuard.swift`
        - `Sources/AgyPulseCore/Models/ComposerStatusBarEvaluator.swift`

        执行要求：
        1. 对比下方脱敏诊断包中的 `summaryBuckets`（原始总结接口）、`userStatusModelQuotas`（模型级接口）、`cachedQuotas` 与 `heldRegressionBucketIDs`，定位根因；
        2. 在 `Tests/AgyPulseCoreTests/` 补充可确定复现该现场的单元测试；
        3. 执行 `swiftlint --strict --quiet` 与 `swift test` 确保 0 违规且全部通过；
        4. 检查提交 diff 不含任何私人邮箱、Token、本机路径或未公开模型代号，再创建分支提交 PR。

        脱敏诊断现场 JSON：
        ```json
        \(sanitizedJSON)
        ```
        """
    }

    static func buildGitHubPRBody(
        observation: String,
        sanitizedJSON: String,
        appVersion: String
    ) -> String {
        let obsText = observation.isEmpty ? "（请在此简述复现步骤或修改内容）" : observation
        return """
        ## 现象与改动说明
        - AgyPulse 版本：`\(appVersion)`
        - 问题/需求说明：\(obsText)

        <details>
        <summary>脱敏配额诊断快照（已自动剔除 Token、邮箱与用户路径）</summary>

        ```json
        \(sanitizedJSON)
        ```

        </details>

        ## 提交前自检
        - [ ] 已在 `Tests/AgyPulseCoreTests/` 补充复现或回归测试
        - [ ] `swiftlint --strict --quiet` 与 `swift test` 全部通过
        - [ ] 已确认不包含个人邮箱、Token、本机路径或未公开内部代号
        """
    }

    static func buildGitHubIssueURL(
        observation: String,
        sanitizedJSON: String,
        appVersion: String
    ) -> URL {
        let title = observation.isEmpty
            ? "[Quota] 配额/倒计时显示与官方不一致（\(appVersion)）"
            : "[Quota] \(String(observation.prefix(64)))"
        let fullBody = buildIssueBody(observation: observation, jsonSnippet: sanitizedJSON, appVersion: appVersion)
        if let candidate = composeIssueURL(title: title, body: fullBody),
           candidate.absoluteString.count <= maxIssueURLCharacterLength {
            return candidate
        }
        let truncatedJSON = String(sanitizedJSON.prefix(1800))
            + "\n...（JSON 过长已截断，AgyPulse 已将完整脱敏 JSON 复制到剪贴板，请直接粘贴替换）"
        let shortBody = buildIssueBody(observation: observation, jsonSnippet: truncatedJSON, appVersion: appVersion)
        if let candidate = composeIssueURL(title: title, body: shortBody),
           candidate.absoluteString.count <= maxIssueURLCharacterLength {
            return candidate
        }
        let fallbackBody = "版本：\(appVersion)\n现象：\(observation)\n\n完整脱敏诊断 JSON 已复制到剪贴板，请直接在此粘贴："
        return composeIssueURL(title: title, body: fallbackBody) ?? URL(string: newIssueBaseURLString) ?? URL(fileURLWithPath: "/")
    }

    static func buildIssueBody(observation: String, jsonSnippet: String, appVersion: String) -> String {
        let obsLine = observation.isEmpty ? "（请补充官方界面实际显示的数值与差异）" : observation
        return """
        ### 问题描述
        - 版本：\(appVersion)
        - 对比官方客户端差异：\(obsLine)

        ### 脱敏诊断现场（已自动剔除 Token、邮箱与本地路径）
        ```json
        \(jsonSnippet)
        ```
        """
    }

    static func composeIssueURL(title: String, body: String) -> URL? {
        var components = URLComponents(string: newIssueBaseURLString)
        components?.queryItems = [
            URLQueryItem(name: "labels", value: "bug,quota"),
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "body", value: body),
        ]
        return components?.url
    }

    static func makeCompactFileTimestamp(fromISO iso: String) -> String {
        let digits = iso.filter(\.isNumber)
        if digits.count >= 14 {
            let prefix = String(digits.prefix(8))
            let time = String(digits.dropFirst(8).prefix(6))
            return "\(prefix)-\(time)"
        }
        return "snapshot"
    }
}
