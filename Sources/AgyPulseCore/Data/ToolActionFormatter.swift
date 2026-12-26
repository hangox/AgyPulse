import Foundation

/// 步骤动作提取结果（包含聚合动作列表与单行思考预览）
public struct ExtractedStepActions: Equatable, Sendable {
    public var actions: [ToolAction]
    public var thinkingPreview: String

    public init(actions: [ToolAction] = [], thinkingPreview: String = "") {
        self.actions = actions
        self.thinkingPreview = thinkingPreview
    }
}

/// 工具调用与步骤响应格式化器（100% 对齐 main.mjs 的 formatToolAction 与 extractStepActions）
public enum ToolActionFormatter {
    private static let markdownStripSet = CharacterSet(charactersIn: "#*`>_~")

    /// 去除 Markdown 标记符、折叠连续空白并按 UTF-16 长度上限截断加省略号（对齐 JS cleanOneLine）
    public static func cleanOneLine(_ raw: String?, maxLen: Int = 70) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        let strippedScalars = raw.unicodeScalars.filter { !markdownStripSet.contains($0) }
        let normalized = collapseWhitespace(String(String.UnicodeScalarView(strippedScalars)))
        return truncateByUTF16(normalized, maxLen: maxLen)
    }

    /// 折叠连续空白与换行为单空格并按 UTF-16 长度上限截断（保留 `#`、`_`、`` ` `` 等用户输入原字符）
    public static func collapseSingleLine(_ raw: String?, maxLen: Int = 120) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        let normalized = collapseWhitespace(raw)
        return truncateByUTF16(normalized, maxLen: maxLen)
    }

    /// 格式化单个工具调用记录，提取悬停复制所需的完整命令或文件路径（限长 2048）
    public static func formatToolAction(toolName: String, rawArgs: String) -> ToolAction {
        let args = parseJSONDictionary(rawArgs)
        switch toolName {
        case "run_command":
            return formatRunCommand(args: args)
        case "read_file":
            return formatReadFile(args: args)
        case "edit_file":
            return formatFileMutation(kind: .edit, badge: L10n.tr("编辑", en: "Edit"), args: args)
        case "write_file":
            return formatFileMutation(kind: .write, badge: L10n.tr("写入", en: "Write"), args: args)
        case "search_web":
            let query = stringArg(args, "query")
            return ToolAction(
                kind: .web,
                badge: L10n.tr("网页搜索", en: "Web Search"),
                text: cleanOneLine(query, maxLen: 48),
                detail: cleanOneLine(query, maxLen: 140)
            )
        case "search_marketplace":
            return formatMarketplace(args: args)
        default:
            return formatAuxiliaryToolAction(toolName: toolName, rawArgs: rawArgs, args: args)
        }
    }

    /// 从 step_payload Protobuf 二进制中提取步骤动作列表与思考预览
    public static func extractStepActions(from payloadData: Data?) -> ExtractedStepActions {
        guard let payloadData,
              !payloadData.isEmpty,
              let planner = ProtobufWireDecoder.decode(payloadData).getSubmessage(20) else {
            return ExtractedStepActions()
        }

        var merged = collectMergedToolActions(from: planner.getDataList(7))
        let replyText = planner.getString(1)
        if !replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let detail = cleanOneLine(replyText, maxLen: 160)
            merged.append(
                ToolAction(
                    kind: .reply,
                    badge: L10n.tr("回复", en: "Reply"),
                    text: truncateByUTF16(detail, maxLen: 56),
                    detail: detail
                )
            )
        }

        let thinkingText = planner.getString(3)
        let trimmedThinking = thinkingText.trimmingCharacters(in: .whitespacesAndNewlines)
        let thinkingPreview = trimmedThinking.isEmpty ? "" : cleanOneLine(thinkingText, maxLen: 100)
        if merged.isEmpty && !thinkingPreview.isEmpty {
            merged.append(
                ToolAction(
                    kind: .think,
                    badge: L10n.tr("思考", en: "Think"),
                    text: truncateByUTF16(thinkingPreview, maxLen: 52),
                    detail: thinkingPreview
                )
            )
        }

        return ExtractedStepActions(actions: merged, thinkingPreview: thinkingPreview)
    }
}

// MARK: - 内部格式化与字符串清洗辅助扩展

private extension ToolActionFormatter {
    static func collectMergedToolActions(from toolBlocks: [Data]) -> [ToolAction] {
        var merged: [ToolAction] = []
        for blockData in toolBlocks where !blockData.isEmpty {
            let toolMap = ProtobufWireDecoder.decode(blockData)
            let toolName = toolMap.getString(2)
            guard !toolName.isEmpty else { continue }
            let action = formatToolAction(toolName: toolName, rawArgs: toolMap.getString(3))
            if let last = merged.last, last.kind == action.kind && last.text == action.text {
                var updated = last
                updated.count += 1
                if updated.copyPayload == nil {
                    updated.copyPayload = action.copyPayload
                }
                merged[merged.count - 1] = updated
            } else {
                merged.append(action)
            }
        }
        return merged
    }

    static func collapseWhitespace(_ input: String) -> String {
        var normalized = ""
        normalized.reserveCapacity(input.utf8.count)
        var inWhitespace = false
        for ch in input {
            if ch.isWhitespace || ch.isNewline {
                if !normalized.isEmpty {
                    inWhitespace = true
                }
            } else {
                if inWhitespace {
                    normalized.append(" ")
                    inWhitespace = false
                }
                normalized.append(ch)
            }
        }
        return normalized
    }

    static func truncateByUTF16(_ normalized: String, maxLen: Int) -> String {
        let utf16View = normalized.utf16
        if utf16View.count <= maxLen {
            return normalized
        }
        let targetIdx = utf16View.index(utf16View.startIndex, offsetBy: maxLen)
        if let scalarIdx = targetIdx.samePosition(in: normalized) {
            return String(normalized[..<scalarIdx]) + "…"
        }
        let safeIdx = utf16View.index(before: targetIdx)
        if let safeScalarIdx = safeIdx.samePosition(in: normalized) {
            return String(normalized[..<safeScalarIdx]) + "…"
        }
        return String(normalized.prefix(maxLen)) + "…"
    }

    static func formatRunCommand(args: [String: Any]) -> ToolAction {
        let cmdLine = stringArg(args, "CommandLine")
        let detail = cleanOneLine(cmdLine, maxLen: 160)
        let summary = nonEmpty(stringArg(args, "toolSummary")) ?? truncateByUTF16(detail, maxLen: 52)
        return ToolAction(
            kind: .cmd,
            badge: L10n.tr("终端", en: "Shell"),
            text: nonEmpty(summary) ?? L10n.tr("执行终端命令", en: "Run command"),
            detail: detail,
            copyPayload: cmdLine
        )
    }

    static func formatReadFile(args: [String: Any]) -> ToolAction {
        let rawPath = stringArg(args, "Path")
        let fileName = nonEmpty(rawPath).map { pathBasename($0) } ?? L10n.tr("文件", en: "File")
        let startLine = intArg(args, "StartLine")
        let endLine = intArg(args, "EndLine")
        let rangeSuffix: String
        if startLine != 0 || endLine != 0 {
            let startPart = startLine != 0 ? "\(startLine)" : "1"
            let endPart = endLine != 0 ? "\(endLine)" : "end"
            rangeSuffix = " (L\(startPart)-\(endPart))"
        } else {
            rangeSuffix = ""
        }
        return ToolAction(
            kind: .read,
            badge: L10n.tr("读取", en: "Read"),
            text: "\(fileName)\(rangeSuffix)",
            detail: cleanOneLine(rawPath, maxLen: 160),
            copyPayload: rawPath
        )
    }

    static func formatFileMutation(
        kind: ToolActionKind,
        badge: String,
        args: [String: Any]
    ) -> ToolAction {
        let rawPath = stringArg(args, "Path")
        let fileName = nonEmpty(rawPath).map { pathBasename($0) } ?? L10n.tr("文件", en: "File")
        return ToolAction(
            kind: kind,
            badge: badge,
            text: fileName,
            detail: cleanOneLine(rawPath, maxLen: 160),
            copyPayload: rawPath
        )
    }

    static func formatMarketplace(args: [String: Any]) -> ToolAction {
        let queries = (args["queries"] as? [Any])?.compactMap { $0 as? String } ?? []
        let joined = queries.joined(separator: ", ")
        return ToolAction(
            kind: .plugin,
            badge: L10n.tr("插件市场", en: "Marketplace"),
            text: nonEmpty(joined) ?? L10n.tr("检索插件", en: "Search plugins"),
            detail: cleanOneLine(joined, maxLen: 120)
        )
    }

    static func formatAuxiliaryToolAction(
        toolName: String,
        rawArgs: String,
        args: [String: Any]
    ) -> ToolAction {
        switch toolName {
        case "invoke_subagent":
            let roleText = nonEmpty(stringArg(args, "Role"))
                ?? nonEmpty(stringArg(args, "TypeName"))
                ?? L10n.tr("启动子代理", en: "Launch subagent")
            return ToolAction(
                kind: .agent,
                badge: L10n.tr("子代理", en: "Subagent"),
                text: roleText,
                detail: cleanOneLine(stringArg(args, "Prompt"), maxLen: 140)
            )
        case "send_message":
            let recipient = String((stringArg(args, "Recipient") ?? "").prefix(8))
            return ToolAction(
                kind: .agent,
                badge: L10n.tr("消息", en: "Message"),
                text: L10n.tr("发消息给 \(recipient)", en: "Message \(recipient)"),
                detail: cleanOneLine(stringArg(args, "Message"), maxLen: 140)
            )
        case "call_mcp_tool":
            let server = stringArg(args, "ServerName") ?? ""
            let mcpTool = stringArg(args, "ToolName") ?? ""
            return ToolAction(
                kind: .mcp,
                badge: "MCP",
                text: "\(server)/\(mcpTool)",
                detail: cleanOneLine(rawArgs, maxLen: 140)
            )
        default:
            return formatTaskOrGenericTool(toolName: toolName, rawArgs: rawArgs, args: args)
        }
    }

    static func formatTaskOrGenericTool(
        toolName: String,
        rawArgs: String,
        args: [String: Any]
    ) -> ToolAction {
        if let planAction = formatFocusOrStepsTool(toolName: toolName, rawArgs: rawArgs, args: args) {
            return planAction
        }
        if toolName == "manage_task" {
            let action = nonEmpty(stringArg(args, "Action")) ?? L10n.tr("管理", en: "Manage")
            let taskId = stringArg(args, "TaskId") ?? ""
            let label = "\(action) \(taskId)".trimmingCharacters(in: .whitespacesAndNewlines)
            return ToolAction(
                kind: .cmd,
                badge: L10n.tr("后台任务", en: "Task"),
                text: label,
                detail: cleanOneLine(rawArgs, maxLen: 120)
            )
        }
        if toolName == "ask_question" {
            let firstQuestion = extractFirstQuestion(from: args)
                ?? L10n.tr("向用户确认选项", en: "Confirm with user")
            return ToolAction(
                kind: .reply,
                badge: L10n.tr("提问", en: "Ask"),
                text: cleanOneLine(firstQuestion, maxLen: 48),
                detail: ""
            )
        }
        if toolName == "exit_plan_mode" {
            return ToolAction(
                kind: .think,
                badge: L10n.tr("执行计划", en: "Plan"),
                text: L10n.tr("提交执行计划", en: "Submit plan"),
                detail: cleanOneLine(stringArg(args, "plan"), maxLen: 140)
            )
        }
        if toolName == "enter_plan_mode" {
            return ToolAction(
                kind: .think,
                badge: L10n.tr("规划复核", en: "Plan Review"),
                text: L10n.tr("进入规划模式", en: "Enter plan mode"),
                detail: cleanOneLine(stringArg(args, "reason"), maxLen: 140)
            )
        }
        let cleaned = cleanOneLine(rawArgs, maxLen: 46)
        return ToolAction(
            kind: .tool,
            badge: cleanOneLine(nonEmpty(toolName) ?? L10n.tr("工具", en: "Tool"), maxLen: 16),
            text: nonEmpty(cleaned) ?? toolName,
            detail: cleanOneLine(rawArgs, maxLen: 120)
        )
    }

    static func formatFocusOrStepsTool(
        toolName: String,
        rawArgs: String,
        args: [String: Any]
    ) -> ToolAction? {
        switch toolName {
        case "update_focus":
            let focus = cleanOneLine(stringArg(args, "focus"), maxLen: 48)
            return ToolAction(
                kind: .think,
                badge: L10n.tr("状态", en: "Focus"),
                text: nonEmpty(focus) ?? L10n.tr("更新工作焦点", en: "Update focus"),
                detail: cleanOneLine(stringArg(args, "focus"), maxLen: 140)
            )
        case "update_steps":
            let steps = (args["steps"] as? [[String: Any]]) ?? []
            let activeTitle = steps
                .first { ($0["status"] as? String) == "in_progress" }
                .flatMap { stringArg($0, "title") }
            let fallbackText = steps.isEmpty
                ? L10n.tr("更新步骤清单", en: "Update steps")
                : L10n.tr("更新 \(steps.count) 项步骤", en: "Update \(steps.count) steps")
            let text = nonEmpty(cleanOneLine(activeTitle, maxLen: 48)) ?? fallbackText
            return ToolAction(
                kind: .think,
                badge: L10n.tr("清单", en: "Steps"),
                text: text,
                detail: cleanOneLine(activeTitle ?? rawArgs, maxLen: 140)
            )
        default:
            return nil
        }
    }

    static func parseJSONDictionary(_ rawArgs: String) -> [String: Any] {
        guard !rawArgs.isEmpty, let data = rawArgs.data(using: .utf8) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    static func stringArg(_ dict: [String: Any], _ key: String) -> String? {
        if let str = dict[key] as? String { return str }
        if let num = dict[key] as? NSNumber { return num.stringValue }
        return nil
    }

    static func intArg(_ dict: [String: Any], _ key: String) -> Int {
        if let val = dict[key] as? Int { return val }
        if let num = dict[key] as? NSNumber { return num.intValue }
        if let str = dict[key] as? String, let parsed = Int(str) { return parsed }
        return 0
    }

    static func extractFirstQuestion(from dict: [String: Any]) -> String? {
        guard let list = dict["questions"] as? [[String: Any]],
              let first = list.first,
              let question = first["question"] as? String else {
            return nil
        }
        return nonEmpty(question)
    }
}

extension ToolActionFormatter {
    static func nonEmpty(_ str: String?) -> String? {
        guard let str, !str.isEmpty else { return nil }
        return str
    }

    static func pathBasename(_ rawPath: String) -> String {
        let trimmedSlashes = rawPath.replacingOccurrences(
            of: "/+$",
            with: "",
            options: .regularExpression
        )
        guard !trimmedSlashes.isEmpty else { return "" }
        if let slashIndex = trimmedSlashes.lastIndex(of: "/") {
            return String(trimmedSlashes[trimmedSlashes.index(after: slashIndex)...])
        }
        return trimmedSlashes
    }
}
