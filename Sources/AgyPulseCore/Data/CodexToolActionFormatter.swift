import Foundation

/// Codex 会话工具调用与完成事件的语义分类及可读摘要格式化器
enum CodexToolActionFormatter {
    /// 将 Codex 工具名称映射为 AgyPulse 统一动作分类与短徽章
    static func classifyTool(name: String) -> (kind: ToolActionKind, badge: String) {
        let lower = name.lowercased()
        if lower.contains("exec") || lower.contains("shell") || lower.contains("bash") || lower.contains("terminal") {
            return (.cmd, L10n.tr("终端", en: "Shell"))
        }
        if lower.contains("patch") || lower.contains("edit") || lower.contains("write") || lower.contains("append_to_file") {
            return (.edit, L10n.tr("编辑", en: "Edit"))
        }
        if lower.contains("read") || lower.contains("view") || lower.contains("find") || lower.contains("grep") {
            return (.read, L10n.tr("读取", en: "Read"))
        }
        if lower.contains("web") || lower.contains("search") || lower.contains("browser") {
            return (.web, L10n.tr("检索", en: "Web"))
        }
        if lower.contains("mcp") {
            return (.mcp, "MCP")
        }
        if lower.contains("agent") || lower.contains("spawn") || lower == "send_message" || lower == "followup_task" {
            return (.agent, L10n.tr("子代理", en: "Agent"))
        }
        return (.tool, L10n.tr("工具", en: "Tool"))
    }

    /// 剥离 shell 样板前缀并压缩为单行命令摘要
    static func summarizeShellCommand(_ raw: String, maxLen: Int = 52) -> String {
        var current = ToolActionFormatter.collapseSingleLine(raw, maxLen: 240)
        guard !current.isEmpty else { return "" }

        let patterns = [
            #"^(?i)set\s+-[^;&]+?(?:\s*;\s*|\s*&&\s*)"#,
            #"^(?i)pwd(?:\s*;\s*|\s*&&\s*)"#,
            #"^(?i)cd\s+(?:[^;&]|\\;)+?(?:\s*;\s*|\s*&&\s*)"#,
        ]
        for _ in 0..<2 {
            var strippedThisRound = false
            for pattern in patterns {
                if let range = current.range(of: pattern, options: .regularExpression) {
                    let candidate = String(current[range.upperBound...])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !candidate.isEmpty {
                        current = candidate
                        strippedThisRound = true
                        break
                    }
                }
            }
            if !strippedThisRound { break }
        }
        return ToolActionFormatter.collapseSingleLine(current, maxLen: maxLen)
    }

    /// 将 `["/bin/zsh", "-lc", "..."]` 类型的命令数组解包为实际命令行文本
    static func unwrapShellCommandArray(_ parts: [String]) -> String? {
        let trimmed = parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !trimmed.isEmpty else { return nil }
        let shellName = ToolActionFormatter.pathBasename(trimmed[0]).lowercased()
        let shells: Set<String> = ["sh", "bash", "zsh", "fish"]
        let flags: Set<String> = ["-c", "-lc", "-ic"]
        if trimmed.count >= 3, shells.contains(shellName), flags.contains(trimmed[1]) {
            return ToolActionFormatter.nonEmpty(trimmed[2])
        }
        return trimmed.joined(separator: " ")
    }

    /// 根据 `response_item` 工具名与原始传参构建统一 `ToolAction`
    static func formatToolCall(name: String, rawArguments: String?) -> ToolAction {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = trimmedName.isEmpty ? "tool" : trimmedName
        let lower = effectiveName.lowercased()
        let rawArgs = ToolActionFormatter.nonEmpty(rawArguments?.trimmingCharacters(in: .whitespacesAndNewlines))

        if lower == "exec" {
            return formatExecWrapper(name: effectiveName, rawArgs: rawArgs)
        }
        if ["exec_command", "shell", "shell_command", "bash", "terminal"].contains(lower) {
            return formatShellTool(name: effectiveName, rawArgs: rawArgs)
        }
        if ["apply_patch", "write_file", "append_to_file", "read_file", "edit_file", "view_image"].contains(lower) {
            return formatFileOrPatchTool(name: effectiveName, rawArgs: rawArgs)
        }
        if lower == "js" {
            return formatJSTool(name: effectiveName, rawArgs: rawArgs)
        }
        if ["spawn_agent", "send_message", "followup_task", "wait_agent", "wait", "sleep"].contains(lower) {
            return formatAgentOrWaitTool(name: effectiveName, rawArgs: rawArgs)
        }
        if ["update_plan", "request_user_input_async", "send_message_to_user_async"].contains(lower) {
            return formatPlanOrPromptTool(name: effectiveName, rawArgs: rawArgs)
        }
        return formatGenericTool(name: effectiveName, rawArgs: rawArgs)
    }
}

// MARK: - 工具调用解析分支

private extension CodexToolActionFormatter {
    static func formatExecWrapper(name: String, rawArgs: String?) -> ToolAction {
        guard let rawArgs else {
            return ToolAction(kind: .cmd, badge: L10n.tr("终端", en: "Shell"), text: name, detail: name)
        }
        if rawArgs.contains("apply_patch"), let patchPath = extractPatchTargetPath(from: rawArgs) {
            let base = ToolActionFormatter.pathBasename(patchPath)
            return ToolAction(
                kind: .edit,
                badge: L10n.tr("编辑", en: "Edit"),
                text: base.isEmpty ? patchPath : base,
                detail: ToolActionFormatter.collapseSingleLine(patchPath, maxLen: 160),
                copyPayload: patchPath
            )
        }
        if rawArgs.contains("tools.exec_command"), let cmd = extractExecCommandLiteral(from: rawArgs) {
            return makeShellAction(rawCommand: cmd, fallbackName: name)
        }
        if rawArgs.contains("eval(load("), let cmd = extractEvalLoadLiteral(from: rawArgs) {
            return makeShellAction(rawCommand: cmd, fallbackName: name)
        }
        if rawArgs.contains("tools.web") || rawArgs.contains("web__run") {
            let query = extractFirstNamedString(keys: ["q", "query", "url", "ref_id"], from: rawArgs)
                ?? "web_run"
            return ToolAction(
                kind: .web,
                badge: L10n.tr("检索", en: "Web"),
                text: ToolActionFormatter.collapseSingleLine(query, maxLen: 52),
                detail: ToolActionFormatter.collapseSingleLine(query, maxLen: 160),
                copyPayload: query
            )
        }
        if let subTool = extractEmbeddedSubToolName(from: rawArgs) {
            let classified = classifyTool(name: subTool)
            return ToolAction(
                kind: classified.kind,
                badge: classified.badge,
                text: ToolActionFormatter.collapseSingleLine(subTool, maxLen: 52),
                detail: ToolActionFormatter.collapseSingleLine(rawArgs, maxLen: 160)
            )
        }
        let isStoreWrapper = rawArgs.hasPrefix("store(")
        let preview = isStoreWrapper ? name : ToolActionFormatter.collapseSingleLine(rawArgs, maxLen: 48)
        return ToolAction(
            kind: .cmd,
            badge: L10n.tr("终端", en: "Shell"),
            text: preview.isEmpty ? name : preview,
            detail: isStoreWrapper ? name : ToolActionFormatter.collapseSingleLine(rawArgs, maxLen: 160)
        )
    }

    static func formatShellTool(name: String, rawArgs: String?) -> ToolAction {
        let extracted = rawArgs.flatMap { raw -> String? in
            if let obj = parseJSONObject(raw) {
                if let arr = obj["command"] as? [String], let unwrapped = unwrapShellCommandArray(arr) {
                    return unwrapped
                }
                if let cmd = obj["command"] as? String ?? obj["cmd"] as? String {
                    return cmd
                }
            }
            return extractJSONString(keys: ["command", "cmd"], from: raw)
        }
        guard let cmd = ToolActionFormatter.nonEmpty(extracted) else {
            return ToolAction(kind: .cmd, badge: L10n.tr("终端", en: "Shell"), text: name, detail: name)
        }
        return makeShellAction(rawCommand: cmd, fallbackName: name)
    }

    static func formatFileOrPatchTool(name: String, rawArgs: String?) -> ToolAction {
        let classified = classifyTool(name: name)
        guard let rawArgs else {
            return ToolAction(kind: classified.kind, badge: classified.badge, text: name, detail: name)
        }
        let rawPath: String?
        if name.lowercased() == "apply_patch" {
            rawPath = extractPatchTargetPath(from: rawArgs)
                ?? extractJSONString(keys: ["path", "file_path", "target_file"], from: rawArgs)
        } else {
            rawPath = extractJSONString(keys: ["path", "file_path", "target_file"], from: rawArgs)
        }
        guard let path = ToolActionFormatter.nonEmpty(rawPath) else {
            return ToolAction(kind: classified.kind, badge: classified.badge, text: name, detail: name)
        }
        let base = ToolActionFormatter.pathBasename(path)
        return ToolAction(
            kind: classified.kind,
            badge: classified.badge,
            text: base.isEmpty ? ToolActionFormatter.collapseSingleLine(path, maxLen: 52) : base,
            detail: ToolActionFormatter.collapseSingleLine(path, maxLen: 160),
            copyPayload: path
        )
    }

    static func formatJSTool(name: String, rawArgs: String?) -> ToolAction {
        let badge = L10n.tr("工具", en: "Tool")
        guard let rawArgs else {
            return ToolAction(kind: .tool, badge: badge, text: name, detail: name)
        }
        let summary = extractJSONString(keys: ["title", "code"], from: rawArgs)
        let text = ToolActionFormatter.nonEmpty(summary).map {
            ToolActionFormatter.collapseSingleLine($0, maxLen: 52)
        } ?? name
        let detailSource = ToolActionFormatter.nonEmpty(summary) ?? rawArgs
        return ToolAction(
            kind: .tool,
            badge: badge,
            text: text,
            detail: ToolActionFormatter.collapseSingleLine(detailSource, maxLen: 160)
        )
    }

    static func formatAgentOrWaitTool(name: String, rawArgs: String?) -> ToolAction {
        let lower = name.lowercased()
        let classified = classifyTool(name: name)
        guard let rawArgs else {
            return ToolAction(kind: classified.kind, badge: classified.badge, text: name, detail: name)
        }
        if ["wait", "wait_agent", "sleep"].contains(lower) {
            if let cellId = extractJSONString(keys: ["cell_id"], from: rawArgs) {
                let text = "\(name) \(cellId)"
                return ToolAction(kind: classified.kind, badge: classified.badge, text: text, detail: text)
            }
            if let ms = extractJSONInt(keys: ["timeout_ms", "duration_ms"], from: rawArgs), ms > 0 {
                let secText = ms >= 1_000 ? "\(ms / 1_000)s" : "\(ms)ms"
                let text = "\(name) \(secText)"
                return ToolAction(kind: classified.kind, badge: classified.badge, text: text, detail: text)
            }
            return ToolAction(kind: classified.kind, badge: classified.badge, text: name, detail: name)
        }

        let target = extractJSONString(keys: ["task_name", "target", "agent_path", "name"], from: rawArgs)
        let text = ToolActionFormatter.nonEmpty(target).map {
            ToolActionFormatter.collapseSingleLine($0, maxLen: 52)
        } ?? name
        return ToolAction(kind: .agent, badge: L10n.tr("子代理", en: "Agent"), text: text, detail: text)
    }

    static func formatPlanOrPromptTool(name: String, rawArgs: String?) -> ToolAction {
        let badge = L10n.tr("工具", en: "Tool")
        guard let rawArgs else {
            return ToolAction(kind: .tool, badge: badge, text: name, detail: name)
        }
        var extracted: String?
        if name.lowercased() == "update_plan", let obj = parseJSONObject(rawArgs),
           let plan = obj["plan"] as? [[String: Any]] {
            let active = plan.first { ($0["status"] as? String) == "in_progress" } ?? plan.first
            extracted = active?["step"] as? String
        } else if let obj = parseJSONObject(rawArgs),
                  let questions = obj["questions"] as? [[String: Any]],
                  let first = questions.first {
            extracted = (first["title"] as? String) ?? (first["question"] as? String)
        }
        if extracted == nil {
            extracted = extractJSONString(keys: ["step", "title", "message"], from: rawArgs)
        }
        let text = ToolActionFormatter.nonEmpty(extracted).map {
            ToolActionFormatter.collapseSingleLine($0, maxLen: 52)
        } ?? name
        let detail = ToolActionFormatter.nonEmpty(extracted).map {
            ToolActionFormatter.collapseSingleLine($0, maxLen: 160)
        } ?? name
        return ToolAction(kind: .tool, badge: badge, text: text, detail: detail)
    }

    static func formatGenericTool(name: String, rawArgs: String?) -> ToolAction {
        let classified = classifyTool(name: name)
        guard let rawArgs else {
            return ToolAction(kind: classified.kind, badge: classified.badge, text: name, detail: name)
        }
        let keys = ["query", "url", "path", "file_path", "title", "target", "cmd", "command"]
        if let param = extractJSONString(keys: keys, from: rawArgs) {
            let display = ToolActionFormatter.collapseSingleLine(param, maxLen: 52)
            return ToolAction(
                kind: classified.kind,
                badge: classified.badge,
                text: display.isEmpty ? name : display,
                detail: ToolActionFormatter.collapseSingleLine(param, maxLen: 160)
            )
        }
        return ToolAction(kind: classified.kind, badge: classified.badge, text: name, detail: name)
    }
}
