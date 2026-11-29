import Foundation

extension DropletTaskHintEvaluator {
    static let badgeKindMap: [(badge: String, kind: ToolActionKind)] = [
        ("终端", .cmd),
        ("Cmd", .cmd),
        ("后台任务", .cmd),
        ("读取", .read),
        ("Read", .read),
        ("编辑", .edit),
        ("Edit", .edit),
        ("写入", .write),
        ("Write", .write),
        ("网页搜索", .web),
        ("Web", .web),
        ("插件市场", .plugin),
        ("Plugin", .plugin),
        ("子代理", .agent),
        ("Agent", .agent),
        ("消息", .agent),
        ("MCP", .mcp),
        ("提问", .reply),
        ("回复", .reply),
        ("Reply", .reply),
        ("思考", .think),
        ("Think", .think),
    ]

    static func formatHintText(
        rawTarget: String,
        kind: ToolActionKind?,
        emptyFallback: String
    ) -> String {
        let strippedLineSuffix = kind == .read ? stripReadLineRangeSuffix(rawTarget) : rawTarget
        let normalizedPath = simplifyPathIfNeeded(strippedLineSuffix, kind: kind)
        let cleaned = cleanTargetLine(normalizedPath, kind: kind)
        guard !cleaned.isEmpty else {
            return emptyFallback
        }
        let truncated = truncateByVisualUnits(cleaned, limit: maxVisualUnits)
        return truncated.isEmpty ? emptyFallback : truncated
    }

    static func resolveRawTarget(from action: ToolAction) -> String {
        if action.kind == .cmd,
           ["执行终端命令", "Run terminal command"].contains(action.text),
           !action.detail.isEmpty {
            return action.detail
        }
        if !action.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return action.text
        }
        return action.detail
    }

    static func fallbackText(for kind: ToolActionKind?) -> String {
        switch kind {
        case .cmd:
            return L10n.tr("执行命令…", en: "Running command…")
        case .think:
            return L10n.tr("思考中…", en: "Thinking…")
        case .reply:
            return L10n.tr("已回复", en: "Replied")
        default:
            return L10n.tr("执行工具…", en: "Running tool…")
        }
    }

    static func cleanTargetLine(_ input: String, kind: ToolActionKind?) -> String {
        switch kind {
        case .web, .reply, .think:
            return ToolActionFormatter.cleanOneLine(input, maxLen: 120)
        default:
            // 保留文件名、终端命令与 MCP 工具名中的下划线、符号（仅折叠连续空白与换行）
            return input
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
    }

    static func inferKindFromTitle(_ title: String) -> ToolActionKind? {
        for pair in badgeKindMap where title.contains("[\(pair.badge)]") {
            return pair.kind
        }
        return nil
    }

    static func extractBadgeFromTitle(_ title: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"^(?:正在执行|Running) \[([^\]]+)\]:"#),
              let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
              let range = Range(match.range(at: 1), in: title) else {
            return nil
        }
        let badge = String(title[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return badge.isEmpty ? nil : badge
    }

    static func resolveRawTarget(from activity: LiveActivity) -> String {
        if let explicit = activity.actionTarget?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicit.isEmpty {
            return explicit
        }
        let fromTitle = stripExecutingPrefix(from: activity.title)
        if !fromTitle.isEmpty {
            return fromTitle
        }
        return activity.detail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func stripExecutingPrefix(from title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("正在执行工具调用"),
              !trimmed.hasPrefix("Running tool") else {
            return ""
        }
        if let range = trimmed.range(of: #"^(?:正在执行|Running) \[[^\]]+\]:\s*"#, options: .regularExpression) {
            return String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    static func stripReadLineRangeSuffix(_ input: String) -> String {
        input.replacingOccurrences(
            of: #"\s*\(L\d+-(?:\d+|end)\)$"#,
            with: "",
            options: .regularExpression
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func simplifyPathIfNeeded(_ input: String, kind: ToolActionKind?) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("/"),
              kind != .mcp,
              !trimmed.hasPrefix(" ") else {
            return trimmed
        }

        let isLikelyPath = kind == .read
            || kind == .edit
            || kind == .write
            || trimmed.hasPrefix("/")
            || trimmed.hasPrefix("~/")
            || trimmed.hasPrefix("./")
            || !trimmed.contains(" ")

        guard isLikelyPath else {
            return trimmed
        }

        let cleanTrailing = trimmed.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        guard let slashIndex = cleanTrailing.lastIndex(of: "/") else {
            return trimmed
        }
        let basename = String(cleanTrailing[cleanTrailing.index(after: slashIndex)...])
        return basename.isEmpty ? trimmed : basename
    }

    static func truncateByVisualUnits(_ text: String, limit: Double) -> String {
        guard !text.isEmpty else { return "" }
        let total = visualWidth(of: text)
        guard total > limit else {
            return text
        }

        // 预留 1.0 单位给尾部省略号 "…"
        let budget = max(1.0, limit - 1.0)
        var used = 0.0
        var prefix = ""
        for ch in text {
            let weight = visualUnitWeight(of: ch)
            if used + weight > budget {
                break
            }
            prefix.append(ch)
            used += weight
        }
        let trimmedPrefix = prefix.trimmingCharacters(in: .whitespaces)
        return trimmedPrefix.isEmpty ? "…" : "\(trimmedPrefix)…"
    }

    static func visualWidth(of text: String) -> Double {
        text.reduce(0.0) { $0 + visualUnitWeight(of: $1) }
    }

    static func visualUnitWeight(of character: Character) -> Double {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else {
            return 1.5
        }
        return scalar.isASCII ? 1.0 : 1.5
    }
}
