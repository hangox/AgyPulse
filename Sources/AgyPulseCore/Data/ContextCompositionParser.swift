import Foundation

/// 从 Antigravity 会话 `gen_metadata` 单行 Protobuf 载荷中流式统计真实上下文组成
public enum ContextCompositionParser {
    /// 多模态图片附件单张估算 Token 定额（避免按压缩图片字节数算爆）
    public static let estimatedTokensPerImage: Int = 1_120

    /// 单遍遍历字节统计文本估算 Token（零 String 分配，空数据返回 0）
    public static func estimateTextTokens(in data: Data) -> Int {
        guard !data.isEmpty else { return 0 }
        var asciiCount = 0
        var nonAsciiCount = 0
        for byte in data {
            if byte < 0x80 {
                asciiCount += 1
            } else {
                nonAsciiCount += 1
            }
        }
        return Int((Double(asciiCount) / 4.0 + Double(nonAsciiCount) / 1.8).rounded())
    }

    /// 解析单行 `gen_metadata.data` 为轻量上下文组成快照；结构缺失或无效时返回 nil
    public static func parseGenMetadata(idx: Int, data: Data) -> ContextCompositionSnapshot? {
        guard !data.isEmpty else { return nil }
        let root = ProtobufWireDecoder.decode(data)
        guard let request = root.getSubmessage(1) else { return nil }

        var snapshot = ContextCompositionSnapshot(genMetadataIdx: idx)
        if let sysData = request.getData(1) {
            snapshot.systemPromptEstTokens = estimateTextTokens(in: sysData)
        }
        let toolDefs = request.getDataList(8)
        snapshot.toolDefinitionCount = toolDefs.count
        snapshot.toolDefinitionsEstTokens = toolDefs.reduce(0) { $0 + estimateTextTokens(in: $1) }

        var toolNameByCallId: [String: String] = [:]
        for msgData in request.getDataList(2) {
            accumulateChatMessage(
                ProtobufWireDecoder.decode(msgData),
                toolNameByCallId: &toolNameByCallId,
                into: &snapshot
            )
        }
        return snapshot.hasValidData ? snapshot : nil
    }

    /// 将估算快照按当步真实 `usedTokens` 等比归一化校准为视图分段数组
    public static func buildNormalizedSegments(
        from snapshot: ContextCompositionSnapshot,
        usedTokens: Int,
        capTokens: Int
    ) -> [ComposerStatusBarDrawerContextSegment] {
        guard snapshot.hasValidData, usedTokens > 0, capTokens > 0 else { return [] }
        let rawBuckets: [(ContextCompositionCategory, Int)] = [
            (.systemAndTools, snapshot.systemAndToolsEstTokens),
            (.toolOutput, snapshot.toolOutputEstTokens),
            (.conversation, snapshot.conversationEstTokens),
            (.images, max(0, snapshot.imageEstTokens)),
        ].filter { $0.1 > 0 }
        guard !rawBuckets.isEmpty else { return [] }

        let totalEst = rawBuckets.reduce(0) { $0 + $1.1 }
        guard totalEst > 0 else { return [] }

        let scale = Double(usedTokens) / Double(totalEst)
        var allocated = rawBuckets.map { Int((Double($0.1) * scale).rounded()) }
        let residual = usedTokens - allocated.reduce(0, +)
        if residual != 0, let maxIndex = allocated.indices.max(by: { allocated[$0] < allocated[$1] }) {
            allocated[maxIndex] = max(0, allocated[maxIndex] + residual)
        }

        return rawBuckets.enumerated().compactMap { index, bucket in
            let tokens = allocated[index]
            guard tokens > 0 else { return nil }
            let ratioOfCap = min(1.0, Double(tokens) / Double(capTokens))
            let sharePct = Double(tokens) * 100.0 / Double(usedTokens)
            return ComposerStatusBarDrawerContextSegment(
                category: bucket.0,
                title: title(for: bucket.0),
                tokens: tokens,
                ratioOfCap: ratioOfCap,
                shareOfUsedPct: sharePct,
                detailSubtitle: buildDetailSubtitle(category: bucket.0, snapshot: snapshot, scale: scale)
            )
        }
    }
}

// MARK: - 内部消息分桶与子拆解文案辅助

private extension ContextCompositionParser {
    static func accumulateChatMessage(
        _ msg: ProtobufMessage,
        toolNameByCallId: inout [String: String],
        into snapshot: inout ContextCompositionSnapshot
    ) {
        let role = msg.getVarint(2)
        let mediaCount = msg.getDataList(19).count
        if mediaCount > 0 {
            snapshot.imageCount += mediaCount
            snapshot.imageEstTokens += mediaCount * estimatedTokensPerImage
        }

        let textTokens = sumTextListTokens(msg.getDataList(3))
        if role == 2 {
            let thinkTokens = sumTextListTokens(msg.getDataList(11))
            let toolCallDataList = msg.getDataList(6)
            let toolCallTokens = sumTextListTokens(toolCallDataList)
            snapshot.modelAndThinkingEstTokens += textTokens + thinkTokens + toolCallTokens
            for tcData in toolCallDataList {
                let tc = ProtobufWireDecoder.decode(tcData)
                let callId = tc.getString(1)
                let toolName = tc.getString(2)
                if !callId.isEmpty, !toolName.isEmpty {
                    toolNameByCallId[callId] = toolName
                }
            }
            return
        }

        if role == 4 {
            let callId = msg.getString(7)
            let toolName = toolNameByCallId[callId] ?? ""
            classifyToolResponse(tokens: textTokens, toolName: toolName, into: &snapshot)
            return
        }

        snapshot.userAndSystemMsgEstTokens += textTokens
    }

    static func sumTextListTokens(_ dataList: [Data]) -> Int {
        var total = 0
        for item in dataList {
            total += estimateTextTokens(in: item)
        }
        return total
    }

    static func classifyToolResponse(
        tokens: Int,
        toolName: String,
        into snapshot: inout ContextCompositionSnapshot
    ) {
        guard tokens > 0 else { return }
        let lower = toolName.lowercased()
        if lower.contains("command") || lower.contains("terminal") || lower.contains("shell")
            || lower.contains("bash") || lower.contains("task") {
            snapshot.toolOutputTerminalEstTokens += tokens
        } else if lower.contains("read_file") || lower.contains("view_file") || lower.contains("grep")
            || lower.contains("find_by_name") || lower.contains("list_dir") || lower.contains("outline")
            || lower.contains("code_item") {
            snapshot.toolOutputFileReadEstTokens += tokens
        } else if lower.contains("mcp") || lower.contains("search_web") || lower.contains("browser")
            || lower.contains("resource") || lower.contains("web") {
            snapshot.toolOutputSearchMcpEstTokens += tokens
        } else {
            snapshot.toolOutputOtherEstTokens += tokens
        }
    }

    static func title(for category: ContextCompositionCategory) -> String {
        switch category {
        case .systemAndTools:
            return L10n.tr("系统与工具", en: "System & Tools")
        case .toolOutput:
            return L10n.tr("工具输出", en: "Tool Output")
        case .conversation:
            return L10n.tr("对话与思考", en: "Chat & Thinking")
        case .images:
            return L10n.tr("图片", en: "Images")
        }
    }

    static func scaledTokens(_ raw: Int, scale: Double) -> Int {
        guard raw > 0 else { return 0 }
        return max(1, Int((Double(raw) * scale).rounded()))
    }

    static func buildDetailSubtitle(
        category: ContextCompositionCategory,
        snapshot: ContextCompositionSnapshot,
        scale: Double
    ) -> String {
        switch category {
        case .systemAndTools:
            var parts: [String] = []
            let sysTok = scaledTokens(snapshot.systemPromptEstTokens, scale: scale)
            let toolTok = scaledTokens(snapshot.toolDefinitionsEstTokens, scale: scale)
            if sysTok > 0 {
                let sysStr = TelemetryCopyFormatter.formatCompactTokens(sysTok)
                parts.append(L10n.tr("系统指令 \(sysStr)", en: "System \(sysStr)"))
            }
            if toolTok > 0 {
                let cnt = snapshot.toolDefinitionCount
                let toolStr = TelemetryCopyFormatter.formatCompactTokens(toolTok)
                let label = cnt > 0
                    ? L10n.tr("\(cnt) 个工具定义 \(toolStr)", en: "\(cnt) tools \(toolStr)")
                    : L10n.tr("工具定义 \(toolStr)", en: "Tools \(toolStr)")
                parts.append(label)
            }
            return parts.joined(separator: " · ")

        case .toolOutput:
            let subs: [(String, Int)] = [
                (L10n.tr("终端", en: "Terminal"), snapshot.toolOutputTerminalEstTokens),
                (L10n.tr("读取文件", en: "Files"), snapshot.toolOutputFileReadEstTokens),
                (L10n.tr("检索/MCP", en: "Web/MCP"), snapshot.toolOutputSearchMcpEstTokens),
                (L10n.tr("其他工具", en: "Other"), snapshot.toolOutputOtherEstTokens),
            ]
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .prefix(3)
            .map { ($0.0, scaledTokens($0.1, scale: scale)) }
            return subs.map { "\($0.0) \(TelemetryCopyFormatter.formatCompactTokens($0.1))" }.joined(separator: " · ")

        case .conversation:
            var parts: [String] = []
            let userTok = scaledTokens(snapshot.userAndSystemMsgEstTokens, scale: scale)
            let modelTok = scaledTokens(snapshot.modelAndThinkingEstTokens, scale: scale)
            if userTok > 0 {
                let userStr = TelemetryCopyFormatter.formatCompactTokens(userTok)
                parts.append(L10n.tr("用户与系统 \(userStr)", en: "User/Sys \(userStr)"))
            }
            if modelTok > 0 {
                let modelStr = TelemetryCopyFormatter.formatCompactTokens(modelTok)
                parts.append(L10n.tr("回复与思考 \(modelStr)", en: "Reply/Think \(modelStr)"))
            }
            return parts.joined(separator: " · ")

        case .images:
            return L10n.tr("\(snapshot.imageCount) 张图片附件", en: "\(snapshot.imageCount) image attachments")
        }
    }
}
