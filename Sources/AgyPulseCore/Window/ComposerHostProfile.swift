import Foundation

/// 输入框状态条与窗口追踪支持的宿主应用类型
public enum ComposerHostProfile: String, Codable, Equatable, Hashable, Sendable, CaseIterable, Identifiable, CodingKeyRepresentable {
    /// Antigravity 2.0 桌面客户端
    case antigravity
    /// ChatGPT / Codex 桌面客户端（Electron + Codex Framework）
    case codex

    public var id: String { rawValue }

    /// 对应宿主应用的精确 Bundle Identifier
    public var bundleIdentifier: String {
        switch self {
        case .antigravity:
            return "com.google.antigravity"
        case .codex:
            return "com.openai.codex"
        }
    }

    /// 宿主展示名称
    public var displayName: String {
        switch self {
        case .antigravity:
            return "Antigravity"
        case .codex:
            return "ChatGPT"
        }
    }
}

/// 从 ChatGPT (Codex) 聊天输入框 AX 子树顺带提取的零延迟辅助信号
public struct CodexComposerLiveHints: Equatable, Sendable {
    /// 输入框底部模型选择器当前显示的模型名（去除末尾思考深度后缀，如 `"GPT-5"`）
    public var selectedModelLabel: String?
    /// 输入框底部模型选择器当前显示的思考强度标签（如 `"中"` / `"High"`）
    public var selectedEffortLabel: String?
    /// 输入框右侧主动作按钮当前是否处于「停止 / Stop」运行态
    public var isGenerating: Bool
    /// 输入框内上下文圆环指示器报告的占用百分比（空白新对话时为 nil）
    public var contextUsagePercent: Int?

    public static let empty = CodexComposerLiveHints(
        selectedModelLabel: nil,
        selectedEffortLabel: nil,
        isGenerating: false,
        contextUsagePercent: nil
    )

    public init(
        selectedModelLabel: String? = nil,
        selectedEffortLabel: String? = nil,
        isGenerating: Bool = false,
        contextUsagePercent: Int? = nil
    ) {
        self.selectedModelLabel = selectedModelLabel
        self.selectedEffortLabel = selectedEffortLabel
        self.isGenerating = isGenerating
        self.contextUsagePercent = contextUsagePercent
    }

    /// 从 ChatGPT (Codex) 模型选择按钮文案中拆分模型显示名与思考强度（如 `"Model Name\u{00A0} 中"`）
    public static func parseModelSelectorTitle(_ rawTitle: String) -> (model: String?, effort: String?) {
        let normalized = rawTitle
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return (nil, nil) }

        let knownEfforts: Set<String> = [
            "低", "中", "高", "极高", "默认", "自动", "无", "最小",
            "low", "medium", "med", "high", "xhigh", "extra high", "minimal", "none", "auto", "default", "extended",
        ]
        let tokens = normalized.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count >= 2 else {
            return (normalized, nil)
        }
        if let last = tokens.last, knownEfforts.contains(last.lowercased()) {
            let modelPart = tokens.dropLast().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            return (modelPart.isEmpty ? nil : modelPart, last)
        }
        return (normalized, nil)
    }

    /// 从上下文圆环提示文案（如 `"上下文用量：28%"` 或 `"Context usage: 28%"`）解析百分比整数
    public static func parseContextUsagePercent(from rawText: String) -> Int? {
        let lower = rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard lower.contains("上下文") || lower.contains("context"),
              let percentRange = lower.range(of: #"\d{1,3}(?=\s*%)"#, options: .regularExpression) else {
            return nil
        }
        guard let value = Int(lower[percentRange]) else { return nil }
        return min(100, max(0, value))
    }

    /// 判断输入框右下角主动作按钮文案是否表示正在生成（停止 / Stop）
    public static func isStopGeneratingButtonLabel(_ rawText: String) -> Bool {
        let lower = rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        return lower == "停止"
            || lower == "stop"
            || lower.hasPrefix("停止")
            || lower.hasPrefix("stop ")
    }
}

public extension HostWindowCandidateEvaluator {
    /// 判断 URL 是否属于指定宿主应用自身的主界面地址（Antigravity 为本地环回，Codex 为 `app://`）
    static func isPrimaryHostURL(_ rawURL: String, hostProfile: ComposerHostProfile) -> Bool {
        switch hostProfile {
        case .antigravity:
            return isLoopbackHostURL(rawURL)
        case .codex:
            let lower = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lower.hasPrefix("app://")
        }
    }
}

public extension ComposerSemanticSignals {
    /// 判断按钮文案是否命中 ChatGPT (Codex) 权限选择器特征
    static func isCodexPermissionSelectorDescription(_ description: String) -> Bool {
        let lower = description.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        return lower.contains("更改权限")
            || lower.contains("权限")
            || lower.contains("change permission")
            || lower.contains("permissions")
            || lower.contains("approval")
    }

    /// 判断输入框标题或占位文本是否命中 ChatGPT (Codex) 主输入框特征
    static func isCodexMainComposerPlaceholder(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        return lower.contains("codex")
            || lower.contains("chatgpt")
            || lower.contains("ask anything")
            || lower.contains("message chatgpt")
            || lower.contains("message codex")
    }

    /// 识别 ChatGPT 内置 DotDot 等纯即时消息模块的祖先 CSS 类名特征（非 Codex 会话，不挂载状态条）
    static func isCodexNonSessionMessagingAncestorClassList(_ classList: [String]) -> Bool {
        for raw in classList {
            let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !lower.isEmpty else { continue }
            if lower == "messaging-root"
                || lower == "messaging-embedded"
                || lower == "reply-chain-host"
                || lower == "conversation-footer"
                || lower.contains("--messaging-header-inset")
                || lower.contains("--orbit-messages-content-x") {
                return true
            }
        }
        return false
    }

    /// 当输入框缺乏任何模型/权限/主占位语义且仅呈纯聊天发送特征时，判定为非 Codex 会话消息框
    static func isCodexPureMessagingComposer(
        signals: ComposerSemanticSignals,
        textFieldDescription: String,
        textFieldPlaceholder: String
    ) -> Bool {
        guard !signals.hasModelSelector,
              !signals.hasPermissionSelector,
              !signals.hasMainPlaceholder else {
            return false
        }
        let desc = textFieldDescription.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let placeholder = textFieldPlaceholder.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matchesPureDesc = desc == "消息" || desc == "message"
        let matchesPurePlaceholder = placeholder == "发送消息"
            || placeholder == "send a message"
            || placeholder == "send message"
            || placeholder == "message"
        return matchesPureDesc || matchesPurePlaceholder
    }
}
