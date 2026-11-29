import Foundation
import os
import SQLite3

private final class CachedRecapDateFormatter: @unchecked Sendable {
    static let shared = CachedRecapDateFormatter()
    private let lock = OSAllocatedUnfairLock()
    private let formatter: DateFormatter

    private init() {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXXXX"
        self.formatter = df
    }

    func parse(_ raw: String) -> Date? {
        lock.withLock {
            formatter.date(from: raw)
        }
    }
}

/// 静态会话 Recap 只读上下文提取器与 Prompt / 气泡载荷纯函数工厂
public enum SessionRecapContextExtractor {
    private static let maxTurnChars = 480
    private static let maxTailRows = 12
    private static let maxRecentTurns = 6

    /// 从当前快照、summaries 库与会话 SQLite 尾部 12 行提取静态回顾上下文；空白新会话返回 nil
    public static func extract(
        snapshot: TelemetrySnapshot,
        contextCapMode: ContextRingCapMode = .practical500k,
        antigravityDir: URL,
        nowEpochSec: Double = Date().timeIntervalSince1970
    ) -> SessionRecapContext? {
        let convId = snapshot.conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ConversationSQLiteReader.isValidConversationId(convId), snapshot.stats.exists else {
            return nil
        }

        let summaryMeta = readSummaryMetadata(conversationId: convId, antigravityDir: antigravityDir)
        let tail = readTailConversationTurns(conversationId: convId, antigravityDir: antigravityDir)
        let fileEpochSec = resolveConversationFileMtimeSec(conversationId: convId, antigravityDir: antigravityDir)
        let modifiedEpoch = summaryMeta.modifiedEpochSec > 0 ? summaryMeta.modifiedEpochSec : fileEpochSec
        let effectiveEpoch = modifiedEpoch > 0 ? modifiedEpoch : nowEpochSec

        let stats = snapshot.stats
        let capTokens = MiniDotRingEvaluator.contextCapTokens(for: stats.activeModel, mode: contextCapMode)
        let rawRatio = (stats.totalSteps > 0 && capTokens > 0)
            ? Double(stats.summary.latestContextTokens) / Double(capTokens)
            : 0.0
        let contextRatio = min(max(rawRatio, 0.0), 1.0)
        let severity: ContextRingSeverity = contextRatio >= 0.85
            ? .critical
            : (contextRatio >= 0.70 ? .elevated : .normal)

        let lastStepIdx = max(stats.steps.last?.idx ?? -1, tail.maxQueriedIdx)
        let actionTuple = resolveLastActionSummary(stats: stats, fallbackReply: tail.lastReplySummary)
        let shortModel = resolveShortModelName(snapshot: snapshot)

        return SessionRecapContext(
            conversationId: convId,
            title: snapshot.conversationTitle.isEmpty ? String(convId.prefix(8)) : snapshot.conversationTitle,
            workspaceName: summaryMeta.workspaceName,
            lastModifiedEpochSec: effectiveEpoch,
            lastStepIdx: lastStepIdx,
            totalSteps: stats.totalSteps,
            activeModelShort: shortModel,
            isPlanExecute: stats.orchestrator != nil,
            contextTokens: stats.summary.latestContextTokens,
            contextRatio: contextRatio,
            severity: severity,
            lastUserPrompt: tail.lastUserPrompt,
            lastActionBadge: actionTuple.badge,
            lastActionSummary: actionTuple.summary,
            recentTurns: tail.recentTurns
        )
    }

    /// 格式化距今相对时间（刚刚 / Nm前 / Nh前 / 昨天 / N天前）
    public static func formatRelativeAge(modifiedEpochSec: Double, nowEpochSec: Double) -> String {
        guard modifiedEpochSec > 0 else { return L10n.tr("刚刚", en: "Just now") }
        let delta = max(0, nowEpochSec - modifiedEpochSec)
        if delta < 60 { return L10n.tr("刚刚", en: "Just now") }
        if delta < 3600 {
            let mins = Int(delta / 60)
            return L10n.tr("\(mins)m前", en: "\(mins)m ago")
        }
        if delta < 86400 {
            let hours = Int(delta / 3600)
            return L10n.tr("\(hours)h前", en: "\(hours)h ago")
        }
        if delta < 172_800 { return L10n.tr("昨天", en: "Yesterday") }
        let days = Int(delta / 86400)
        return L10n.tr("\(days)天前", en: "\(days)d ago")
    }

    /// 构造喂给轻量模型的 Recap 提示词（根据当前应用语言输出简体中文或英文指令，聚焦当前进展与下一步行动）
    public static func buildPrompt(from context: SessionRecapContext) -> String {
        let isEnglish = L10n.isEnglish
        var lines: [String] = isEnglish ? [
            "Summarize the following coding/AI assistant session into 1–2 concise sentences in English (about 20–45 words):",
            "Rules: 1) First sentence: state what has been completed or where it is blocked; "
                + "2) Second sentence: state what needs user confirmation or the next step; "
                + "3) Plain natural text only — no Markdown, quotes, or prefixes like 'Recap:' or 'Summary:'.",
            "Session title: \(context.title)",
        ] : [
            "请把下面这个编程/AI助手历史会话压缩成 1～2 句精炼的简体中文状态回顾（35～85字）：",
            "要求：1) 第一句说清当前完成了什么或卡在哪里；"
                + "2) 第二句说清下一步需要用户确认或继续做什么；"
                + "3) 纯文本自然表述，严禁 Markdown 符号、引号或“总结：/回顾：”等前缀。",
            "会话标题：\(context.title)",
        ]
        if !context.workspaceName.isEmpty {
            lines.append(isEnglish ? "Workspace: \(context.workspaceName)" : "工作区：\(context.workspaceName)")
        }
        if !context.lastActionSummary.isEmpty {
            let badgeText = context.lastActionBadge.map { "[\($0)] " } ?? ""
            let label = isEnglish ? "Last action: " : "最后动作："
            lines.append("\(label)\(badgeText)\(context.lastActionSummary)")
        }
        if !context.recentTurns.isEmpty {
            lines.append(isEnglish ? "Recent conversation turns:" : "近期对话片段：")
            for turn in context.recentTurns {
                lines.append("[\(turn.roleLabel)] \(turn.text)")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// 构造版式 C · 纯本地问/答兜底载荷（免模型模式或 AI 后台生成期间 0ms 立即顶上）
    public static func makeLocalFallbackPayload(
        from context: SessionRecapContext,
        nowEpochSec: Double,
        isLoading: Bool
    ) -> DropletRecapPayload {
        let footer = buildFooterParts(from: context, nowEpochSec: nowEpochSec)
        let askText = context.lastUserPrompt.isEmpty
            ? L10n.tr("（暂无文字提问，查看该会话最近动态）", en: "(No text prompt yet; check recent session activity)")
            : context.lastUserPrompt
        let answerText = context.lastActionSummary.isEmpty
            ? L10n.tr("该会话暂无步骤输出记录", en: "No step output recorded in this session yet")
            : context.lastActionSummary
        return DropletRecapPayload(
            title: context.title,
            rightMeta: isLoading ? L10n.tr("整理回顾中…", en: "Summarizing…") : footer.rightMeta,
            isLoading: isLoading,
            narrativeText: nil,
            askText: askText,
            answerBadge: context.lastActionBadge,
            answerText: answerText,
            footerPrefix: footer.footerPrefix,
            contextText: footer.contextText,
            contextSeverity: context.severity
        )
    }

    /// 构造版式 A · 叙事回顾载荷（AI 总结结果）
    public static func makeNarrativePayload(
        from context: SessionRecapContext,
        summary: String,
        nowEpochSec: Double
    ) -> DropletRecapPayload {
        let footer = buildFooterParts(from: context, nowEpochSec: nowEpochSec)
        return DropletRecapPayload(
            title: context.title,
            rightMeta: footer.rightMeta,
            isLoading: false,
            narrativeText: summary,
            askText: nil,
            answerBadge: nil,
            answerText: nil,
            footerPrefix: footer.footerPrefix,
            contextText: footer.contextText,
            contextSeverity: context.severity
        )
    }
}

private extension SessionRecapContextExtractor {
    struct FooterParts {
        let rightMeta: String
        let footerPrefix: String
        let contextText: String
    }

    struct TailRawRow {
        let idx: Int
        let stepType: Int
        let payload: Data?
    }

    struct TailExtractionResult {
        let maxQueriedIdx: Int
        let lastUserPrompt: String
        let lastReplySummary: String
        let recentTurns: [SessionRecapTurn]
    }

    static func buildFooterParts(
        from context: SessionRecapContext,
        nowEpochSec: Double
    ) -> FooterParts {
        let age = formatRelativeAge(modifiedEpochSec: context.lastModifiedEpochSec, nowEpochSec: nowEpochSec)
        let rightMeta = [context.workspaceName, age].filter { !$0.isEmpty }.joined(separator: " · ")

        var prefixItems: [String] = []
        if !context.activeModelShort.isEmpty, context.activeModelShort != "-", context.activeModelShort != "Unknown" {
            prefixItems.append(context.activeModelShort)
        }
        if context.isPlanExecute {
            prefixItems.append(L10n.tr("双相", en: "2-Phase"))
        }
        let stepText = context.totalSteps == 1 ? "1 step" : "\(context.totalSteps) steps"
        prefixItems.append(L10n.tr("\(context.totalSteps)步", en: stepText))
        let footerPrefix = prefixItems.joined(separator: " · ")

        let pct = Int((context.contextRatio * 100.0).rounded())
        let tokensText = TelemetryCopyFormatter.formatCompactTokens(context.contextTokens)
        let contextText = context.contextTokens > 0
            ? L10n.tr("上下文 \(tokensText) (\(pct)%)", en: "Ctx \(tokensText) (\(pct)%)")
            : L10n.tr("上下文 0", en: "Ctx 0")
        return FooterParts(rightMeta: rightMeta, footerPrefix: footerPrefix, contextText: contextText)
    }

    static func resolveShortModelName(snapshot: TelemetrySnapshot) -> String {
        if let orch = snapshot.stats.orchestrator, !orch.primaryModelLabel.isEmpty {
            return TelemetryCopyFormatter.shortModelTag(orch.primaryModelLabel)
        }
        let displayModel = TelemetryCopyFormatter.resolvedDisplayModel(
            stats: snapshot.stats,
            fallbackModelLabel: snapshot.preselectedModelLabel
        )
        return TelemetryCopyFormatter.shortModelTag(displayModel)
    }

    static func resolveLastActionSummary(
        stats: ConversationStatsSnapshot,
        fallbackReply: String
    ) -> (badge: String?, summary: String) {
        if let lastAction = stats.steps.last?.actions.last {
            let text = lastAction.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = lastAction.detail.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = text.isEmpty ? detail : text
            if !body.isEmpty {
                return (lastAction.badge, body)
            }
        }
        let cleanFallback = fallbackReply.trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleanFallback.isEmpty ? nil : L10n.tr("回复", en: "Reply"), cleanFallback)
    }

    static func readSummaryMetadata(
        conversationId: String,
        antigravityDir: URL
    ) -> (workspaceName: String, modifiedEpochSec: Double) {
        let dbURL = antigravityDir.appendingPathComponent("conversation_summaries.db")
        guard FileManager.default.fileExists(atPath: dbURL.path),
              let db = try? SQLiteDatabaseHelper.openReadOnly(at: dbURL.path) else {
            return ("", 0)
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT workspace_uris, last_modified_time FROM conversation_summaries WHERE conversation_id = ? LIMIT 1"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return ("", 0)
        }
        defer { sqlite3_finalize(validStmt) }

        sqlite3_bind_text(validStmt, 1, conversationId, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(validStmt) == SQLITE_ROW else {
            return ("", 0)
        }
        let urisJSON = SQLiteDatabaseHelper.readTextColumn(validStmt, index: 0) ?? ""
        let timeStr = SQLiteDatabaseHelper.readTextColumn(validStmt, index: 1) ?? ""
        return (parseWorkspaceName(fromURIsJSON: urisJSON), parseTimestampSeconds(timeStr))
    }

    static func parseWorkspaceName(fromURIsJSON rawJSON: String) -> String {
        guard let data = rawJSON.data(using: .utf8),
              let uris = try? JSONDecoder().decode([String].self, from: data),
              let first = uris.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              !first.isEmpty else {
            return ""
        }
        let trimmed = first.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        if let url = URL(string: trimmed), !url.lastPathComponent.isEmpty, url.lastPathComponent != "/" {
            return url.lastPathComponent
        }
        return (trimmed as NSString).lastPathComponent
    }

    static func parseTimestampSeconds(_ raw: String) -> Double {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        if let date = TelemetryCopyFormatter.parseISO8601Date(trimmed) {
            return date.timeIntervalSince1970
        }
        let normalized = trimmed.replacingOccurrences(of: " ", with: "T")
        return CachedRecapDateFormatter.shared.parse(normalized)?.timeIntervalSince1970 ?? 0
    }

    static func resolveConversationFileMtimeSec(conversationId: String, antigravityDir: URL) -> Double {
        let convDir = antigravityDir.appendingPathComponent("conversations")
        let dbURL = convDir.appendingPathComponent("\(conversationId).db")
        let walURL = convDir.appendingPathComponent("\(conversationId).db-wal")
        return max(SQLiteDatabaseHelper.fileModificationSec(dbURL), SQLiteDatabaseHelper.fileModificationSec(walURL))
    }

    static func readTailConversationTurns(
        conversationId: String,
        antigravityDir: URL
    ) -> TailExtractionResult {
        let dbURL = antigravityDir.appendingPathComponent("conversations/\(conversationId).db")
        guard FileManager.default.fileExists(atPath: dbURL.path),
              let db = try? SQLiteDatabaseHelper.openReadOnly(at: dbURL.path) else {
            return TailExtractionResult(maxQueriedIdx: -1, lastUserPrompt: "", lastReplySummary: "", recentTurns: [])
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT idx, step_type, step_payload FROM steps WHERE step_type IN (14, 15) ORDER BY idx DESC LIMIT \(maxTailRows)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            return TailExtractionResult(maxQueriedIdx: -1, lastUserPrompt: "", lastReplySummary: "", recentTurns: [])
        }
        defer { sqlite3_finalize(validStmt) }

        var rows: [TailRawRow] = []
        var maxIdx = -1
        while sqlite3_step(validStmt) == SQLITE_ROW {
            let idx = Int(sqlite3_column_int64(validStmt, 0))
            let stepType = Int(sqlite3_column_int64(validStmt, 1))
            let payload = SQLiteDatabaseHelper.readBlobColumn(validStmt, index: 2)
            maxIdx = max(maxIdx, idx)
            rows.append(TailRawRow(idx: idx, stepType: stepType, payload: payload))
        }
        rows.reverse()

        return buildTailExtractionResult(from: rows, maxQueriedIdx: maxIdx)
    }

    static func buildTailExtractionResult(
        from orderedRows: [TailRawRow],
        maxQueriedIdx: Int
    ) -> TailExtractionResult {
        var lastUserPrompt = ""
        var lastReplySummary = ""
        var turns: [SessionRecapTurn] = []

        for row in orderedRows {
            autoreleasepool {
                if row.stepType == 14 {
                    guard !StepRowParser.isManualCompactUserInput(payload: row.payload) else { return }
                    let raw = StepRowParser.extractUserInputText(payload: row.payload)
                    let oneLine = ToolActionFormatter.cleanOneLine(raw, maxLen: maxTurnChars)
                    guard !oneLine.isEmpty else { return }
                    lastUserPrompt = oneLine
                    turns.append(SessionRecapTurn(roleLabel: L10n.tr("用户", en: "User"), text: oneLine))
                } else if row.stepType == 15, let payload = row.payload {
                    let planner = ProtobufWireDecoder.decode(payload).getSubmessage(20)
                    let reply = planner?.getString(1).trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let cleanReply = ToolActionFormatter.cleanOneLine(reply, maxLen: maxTurnChars)
                    if !cleanReply.isEmpty {
                        lastReplySummary = ToolActionFormatter.cleanOneLine(reply, maxLen: 160)
                        turns.append(SessionRecapTurn(roleLabel: L10n.tr("助手", en: "Assistant"), text: cleanReply))
                    } else if let action = ToolActionFormatter.extractStepActions(from: payload).actions.last {
                        let summary = "[\(action.badge)] \(action.text.isEmpty ? action.detail : action.text)"
                        lastReplySummary = summary
                        turns.append(SessionRecapTurn(roleLabel: L10n.tr("助手", en: "Assistant"), text: summary))
                    }
                }
            }
        }

        return TailExtractionResult(
            maxQueriedIdx: maxQueriedIdx,
            lastUserPrompt: lastUserPrompt,
            lastReplySummary: lastReplySummary,
            recentTurns: Array(turns.suffix(maxRecentTurns))
        )
    }
}
