import Foundation

// MARK: - item_completed 事件格式化与参数字符串提取

extension CodexToolActionFormatter {
    /// 从 `event_msg/item_completed` 的 `item` 字典提取精准的动作摘要（用于回填泛化 `exec` 包装步骤）
    static func formatCompletedItem(_ item: [String: Any]) -> ToolAction? {
        guard let itemType = item["type"] as? String else { return nil }
        switch itemType {
        case "CommandExecution":
            return formatCompletedCommand(item)
        case "FileChange":
            return formatCompletedFileChange(item)
        case "ImageView":
            return formatCompletedImageView(item)
        case "Extension", "WebSearch":
            return formatCompletedWebSearch(item)
        case "McpToolCall":
            return formatCompletedMcpTool(item)
        case "DynamicToolCall":
            return formatCompletedDynamicTool(item)
        case "SubAgentActivity":
            return formatCompletedSubAgent(item)
        default:
            return nil
        }
    }

    static func makeShellAction(rawCommand: String, fallbackName: String) -> ToolAction {
        let summary = summarizeShellCommand(rawCommand, maxLen: 52)
        let text = summary.isEmpty ? fallbackName : summary
        return ToolAction(
            kind: .cmd,
            badge: L10n.tr("终端", en: "Shell"),
            text: text,
            detail: ToolActionFormatter.collapseSingleLine(rawCommand, maxLen: 160),
            copyPayload: rawCommand
        )
    }
}

private extension CodexToolActionFormatter {
    static func formatCompletedCommand(_ item: [String: Any]) -> ToolAction? {
        var rawCommand: String?
        if let parsedList = item["parsed_cmd"] as? [[String: Any]] {
            for entry in parsedList {
                if let cmd = ToolActionFormatter.nonEmpty(entry["cmd"] as? String) {
                    rawCommand = cmd
                    break
                }
            }
        }
        if rawCommand == nil {
            if let parts = item["command"] as? [String] {
                rawCommand = unwrapShellCommandArray(parts)
            } else if let cmd = item["command"] as? String {
                rawCommand = ToolActionFormatter.nonEmpty(cmd)
            }
        }
        guard let rawCommand else { return nil }
        return makeShellAction(rawCommand: rawCommand, fallbackName: "exec")
    }

    static func formatCompletedFileChange(_ item: [String: Any]) -> ToolAction? {
        var paths: [String] = []
        if let changes = item["changes"] as? [String: Any], !changes.isEmpty {
            paths = changes.keys.sorted()
        } else if let stdout = item["stdout"] as? String {
            for line in stdout.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let prefixes = ["A ", "M ", "D ", "R "]
                if let matched = prefixes.first(where: { trimmed.hasPrefix($0) }) {
                    let path = String(trimmed.dropFirst(matched.count)).trimmingCharacters(in: .whitespaces)
                    if !path.isEmpty { paths.append(path) }
                }
            }
        }
        guard let firstPath = paths.first else { return nil }
        let base = ToolActionFormatter.pathBasename(firstPath)
        let label = base.isEmpty ? firstPath : base
        let text = paths.count > 1 ? "\(label) +\(paths.count - 1)" : label
        return ToolAction(
            kind: .edit,
            badge: L10n.tr("编辑", en: "Edit"),
            text: ToolActionFormatter.collapseSingleLine(text, maxLen: 52),
            detail: ToolActionFormatter.collapseSingleLine(paths.joined(separator: ", "), maxLen: 160),
            copyPayload: firstPath
        )
    }

    static func formatCompletedImageView(_ item: [String: Any]) -> ToolAction? {
        guard let rawPath = ToolActionFormatter.nonEmpty(item["path"] as? String) else { return nil }
        let decodedPath: String
        if rawPath.hasPrefix("file://"), let url = URL(string: rawPath), !url.path.isEmpty {
            decodedPath = url.path
        } else {
            decodedPath = rawPath
        }
        let base = ToolActionFormatter.pathBasename(decodedPath)
        return ToolAction(
            kind: .read,
            badge: L10n.tr("读取", en: "Read"),
            text: base.isEmpty ? ToolActionFormatter.collapseSingleLine(decodedPath, maxLen: 52) : base,
            detail: ToolActionFormatter.collapseSingleLine(decodedPath, maxLen: 160),
            copyPayload: decodedPath
        )
    }

    static func formatCompletedWebSearch(_ item: [String: Any]) -> ToolAction? {
        let action = item["action"] as? [String: Any]
        let query = ToolActionFormatter.nonEmpty(item["query"] as? String)
            ?? ToolActionFormatter.nonEmpty(action?["url"] as? String)
            ?? (action?["queries"] as? [String]).flatMap { ToolActionFormatter.nonEmpty($0.first) }
        guard let query else { return nil }
        return ToolAction(
            kind: .web,
            badge: L10n.tr("检索", en: "Web"),
            text: ToolActionFormatter.collapseSingleLine(query, maxLen: 52),
            detail: ToolActionFormatter.collapseSingleLine(query, maxLen: 160),
            copyPayload: query
        )
    }

    static func formatCompletedMcpTool(_ item: [String: Any]) -> ToolAction? {
        guard let tool = ToolActionFormatter.nonEmpty(item["tool"] as? String) else { return nil }
        let server = ToolActionFormatter.nonEmpty(item["server"] as? String)
        let detail = server.map { "\($0)/\(tool)" } ?? tool
        return ToolAction(
            kind: .mcp,
            badge: "MCP",
            text: ToolActionFormatter.collapseSingleLine(tool, maxLen: 52),
            detail: ToolActionFormatter.collapseSingleLine(detail, maxLen: 160)
        )
    }

    static func formatCompletedDynamicTool(_ item: [String: Any]) -> ToolAction? {
        guard let tool = ToolActionFormatter.nonEmpty(item["tool"] as? String) else { return nil }
        let ns = ToolActionFormatter.nonEmpty(item["namespace"] as? String)
        let detail = ns.map { "\($0)/\(tool)" } ?? tool
        return ToolAction(
            kind: .tool,
            badge: L10n.tr("工具", en: "Tool"),
            text: ToolActionFormatter.collapseSingleLine(tool, maxLen: 52),
            detail: ToolActionFormatter.collapseSingleLine(detail, maxLen: 160)
        )
    }

    static func formatCompletedSubAgent(_ item: [String: Any]) -> ToolAction? {
        guard let path = ToolActionFormatter.nonEmpty(item["agent_path"] as? String) else { return nil }
        let base = ToolActionFormatter.pathBasename(path)
        return ToolAction(
            kind: .agent,
            badge: L10n.tr("子代理", en: "Agent"),
            text: base.isEmpty ? path : base,
            detail: ToolActionFormatter.collapseSingleLine(path, maxLen: 160)
        )
    }
}

// MARK: - 参数字符串与 JS 片段轻量提取

extension CodexToolActionFormatter {
    static func isEncryptedPayload(_ value: String) -> Bool {
        value.hasPrefix("gAAAAAB")
    }

    static func parseJSONObject(_ raw: String) -> [String: Any]? {
        guard raw.first == "{", let data = raw.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func extractJSONString(keys: [String], from raw: String) -> String? {
        if let obj = parseJSONObject(raw) {
            for key in keys {
                if let val = ToolActionFormatter.nonEmpty(obj[key] as? String), !isEncryptedPayload(val) {
                    return val
                }
            }
            return nil
        }
        for key in keys {
            if let val = extractTruncatedJSONStringField(key: key, from: raw),
               !val.isEmpty,
               !isEncryptedPayload(val) {
                return val
            }
        }
        return nil
    }

    static func extractTruncatedJSONStringField(key: String, from raw: String) -> String? {
        if let data = raw.data(using: .utf8),
           let exact = CodexJSONLLineScanner.extractJSONStringField(key, in: data),
           !exact.isEmpty {
            return exact
        }
        let escapedKey = NSRegularExpression.escapedPattern(for: key)
        let pattern = "\"\(escapedKey)\"\\s*:\\s*"
        guard let keyRange = raw.range(of: pattern, options: .regularExpression) else {
            return nil
        }
        return extractJSStringLiteral(startingAt: keyRange.upperBound, in: raw)
    }

    static func extractJSONInt(keys: [String], from raw: String) -> Int? {
        if let obj = parseJSONObject(raw) {
            for key in keys {
                if let num = obj[key] as? NSNumber {
                    return num.intValue
                }
            }
            return nil
        }
        for key in keys {
            let escapedKey = NSRegularExpression.escapedPattern(for: key)
            let pattern = "\"\(escapedKey)\"\\s*:\\s*([0-9]+)"
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
               let range = Range(match.range(at: 1), in: raw),
               let value = Int(raw[range]) {
                return value
            }
        }
        return nil
    }

    static func extractPatchTargetPath(from raw: String) -> String? {
        let pattern = #"\*\*\*\s+(?:Update|Add|Delete)\s+File:\s*([^\r\n`"]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              let range = Range(match.range(at: 1), in: raw) else {
            return nil
        }
        return ToolActionFormatter.nonEmpty(String(raw[range]).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func extractExecCommandLiteral(from raw: String) -> String? {
        guard let range = raw.range(of: "tools.exec_command") else { return nil }
        let suffix = raw[range.upperBound...]
        guard let cmdRange = suffix.range(of: #"cmd\s*:\s*"#, options: .regularExpression) else {
            return nil
        }
        return extractJSStringLiteral(startingAt: cmdRange.upperBound, in: suffix)
    }

    static func extractEvalLoadLiteral(from raw: String) -> String? {
        guard let evalRange = raw.range(of: "eval(load(") else { return nil }
        let afterLoad = raw[evalRange.upperBound...]
        guard let parenRange = afterLoad.range(of: ")(") else { return nil }
        return extractJSStringLiteral(startingAt: parenRange.upperBound, in: afterLoad)
    }

    static func extractFirstNamedString(keys: [String], from raw: String) -> String? {
        for key in keys {
            let escapedKey = NSRegularExpression.escapedPattern(for: key)
            let pattern = "(?:\"|'|\\b)\(escapedKey)(?:\"|')?\\s*:\\s*"
            if let keyRange = raw.range(of: pattern, options: .regularExpression),
               let val = extractJSStringLiteral(startingAt: keyRange.upperBound, in: raw),
               !val.isEmpty {
                return val
            }
        }
        return nil
    }

    static func extractEmbeddedSubToolName(from raw: String) -> String? {
        let pattern = #"\btools\.([A-Za-z0-9_]+)\s*\("#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              let range = Range(match.range(at: 1), in: raw) else {
            return nil
        }
        let rawTool = String(raw[range])
        if rawTool == "exec_command" || rawTool == "apply_patch" {
            return nil
        }
        if let sepRange = rawTool.range(of: "__") {
            let tail = String(rawTool[sepRange.upperBound...])
            return tail.isEmpty ? rawTool : tail
        }
        return rawTool
    }

    /// 提取 JS 字符串字面量（支持反引号、双引号、单引号以及行首截断未闭合场景）
    static func extractJSStringLiteral(startingAt index: String.Index, in text: Substring) -> String? {
        var cursor = index
        while cursor < text.endIndex && text[cursor].isWhitespace {
            cursor = text.index(after: cursor)
        }
        guard cursor < text.endIndex else { return nil }
        let quote = text[cursor]
        guard quote == "`" || quote == "\"" || quote == "'" else { return nil }

        cursor = text.index(after: cursor)
        var out = ""
        out.reserveCapacity(min(256, text.distance(from: cursor, to: text.endIndex)))
        while cursor < text.endIndex && out.count < 512 {
            let ch = text[cursor]
            if ch == "\\" {
                let nextIdx = text.index(after: cursor)
                guard nextIdx < text.endIndex else { break }
                out.append(unescapeJSChar(text[nextIdx]))
                cursor = text.index(after: nextIdx)
                continue
            }
            if ch == quote { break }
            out.append(ch)
            cursor = text.index(after: cursor)
        }
        return ToolActionFormatter.nonEmpty(out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func unescapeJSChar(_ escaped: Character) -> Character {
        switch escaped {
        case "n": return "\n"
        case "r": return "\r"
        case "t": return "\t"
        default: return escaped
        }
    }

    static func extractJSStringLiteral(startingAt index: String.Index, in text: String) -> String? {
        extractJSStringLiteral(startingAt: index, in: text[...])
    }
}
