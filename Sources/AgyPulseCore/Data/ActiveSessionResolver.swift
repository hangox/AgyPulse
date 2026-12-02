import Foundation
import os

/// 单个 pbtxt 文件的修改时间与字节大小增量缓存项
struct CachedAnnotationSlot {
    let mtimeSec: Double
    let fileSize: Int
    let record: AnnotationRecord
}

/// annotations/<id>.pbtxt 解析后的单会话元数据记录
public struct AnnotationRecord: Codable, Equatable, Sendable {
    public var conversationId: String
    public var title: String?
    public var lastUserViewTimeSec: Double
    public var isArchived: Bool
    public var isPlanExecute: Bool

    public init(
        conversationId: String,
        title: String? = nil,
        lastUserViewTimeSec: Double = 0,
        isArchived: Bool = false,
        isPlanExecute: Bool = false
    ) {
        self.conversationId = conversationId
        self.title = title
        self.lastUserViewTimeSec = lastUserViewTimeSec
        self.isArchived = isArchived
        self.isPlanExecute = isPlanExecute
    }
}

/// 多维活跃会话推断输出
public struct ResolvedActiveSession: Codable, Equatable, Sendable {
    public var conversationId: String
    public var title: String
    public var matchedByWindowTitle: Bool
    public var lastUserViewTimeSec: Double
    public var dbModifiedTimeSec: Double
    public var preselectedModelId: Int?
    public var isPlanExecute: Bool

    public init(
        conversationId: String,
        title: String,
        matchedByWindowTitle: Bool,
        lastUserViewTimeSec: Double,
        dbModifiedTimeSec: Double,
        preselectedModelId: Int?,
        isPlanExecute: Bool = false
    ) {
        self.conversationId = conversationId
        self.title = title
        self.matchedByWindowTitle = matchedByWindowTitle
        self.lastUserViewTimeSec = lastUserViewTimeSec
        self.dbModifiedTimeSec = dbModifiedTimeSec
        self.preselectedModelId = preselectedModelId
        self.isPlanExecute = isPlanExecute
    }
}

/// Antigravity 活跃会话与预选模型解析器（融合 pbtxt 查看时间、AXTitle 窗口标题与 SQLite mtime）
public final class ActiveSessionResolver: Sendable {
    private struct PreselectedModelCache {
        let mtimeSec: Double
        let fileSize: UInt64
        let modelId: Int?
    }

    private static let preselectedModelRegex = try? NSRegularExpression(
        pattern: #"last_selected_agent_model\s*:\s*"?(MODEL_PLACEHOLDER_M\d+)"?"#
    )

    public let antigravityDir: URL
    let annotationCache = OSAllocatedUnfairLock(initialState: [String: CachedAnnotationSlot]())
    private let preselectedModelCache = OSAllocatedUnfairLock<PreselectedModelCache?>(initialState: nil)

    public init(
        antigravityDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity")
    ) {
        self.antigravityDir = antigravityDir
    }

    /// 解析单个 annotations/<id>.pbtxt 文本
    public static func parseAnnotationPbtxt(
        _ rawText: String,
        conversationId: String
    ) -> AnnotationRecord {
        let title = PbtxtLexer.extractQuotedField(named: "title", in: rawText)
        let viewSec = PbtxtLexer.extractTimestampSubmessage(
            named: "last_user_view_time",
            in: rawText
        )
        let isArchived = PbtxtLexer.extractBoolField(named: "archived", in: rawText) ?? false
        let isPlanExecute = PbtxtLexer.extractBoolField(named: "plan_execute", in: rawText) ?? false
        return AnnotationRecord(
            conversationId: conversationId,
            title: title,
            lastUserViewTimeSec: viewSec,
            isArchived: isArchived,
            isPlanExecute: isPlanExecute
        )
    }

    /// 解析 antigravity_state.pbtxt 中的 last_selected_agent_model 为数值 modelId
    public static func parsePreselectedModelId(fromStatePbtxt rawText: String) -> Int? {
        guard let regex = preselectedModelRegex,
              let match = regex.firstMatch(
                  in: rawText,
                  range: NSRange(rawText.startIndex..., in: rawText)
              ),
              let tokenRange = Range(match.range(at: 1), in: rawText) else {
            return nil
        }
        return ModelCatalog.parsePlaceholderModelId(String(rawText[tokenRange]))
    }

    /// 读取并按 last_user_view_time 降序返回所有合法 annotations 记录（按文件 mtime+size 增量缓存）
    public func loadAnnotations() -> [AnnotationRecord] {
        let annDirPath = antigravityDir.appendingPathComponent("annotations", isDirectory: true).path
        guard let fileNames = try? FileManager.default.contentsOfDirectory(atPath: annDirPath) else {
            return []
        }

        let snapshot = annotationCache.withLock { $0 }
        var updatedCache: [String: CachedAnnotationSlot] = [:]
        updatedCache.reserveCapacity(fileNames.count)
        var records: [AnnotationRecord] = []
        records.reserveCapacity(fileNames.count)

        for fileName in fileNames where fileName.hasSuffix(".pbtxt") {
            let convId = String(fileName.dropLast(6))
            guard ConversationSQLiteReader.isValidConversationId(convId) else { continue }
            let filePath = "\(annDirPath)/\(fileName)"
            guard let slot = readOrReuseAnnotationSlot(
                filePath: filePath,
                conversationId: convId,
                cachedSlot: snapshot[convId]
            ) else {
                continue
            }
            updatedCache[convId] = slot
            records.append(slot.record)
        }

        let finalCache = updatedCache
        annotationCache.withLock { $0 = finalCache }
        records.sort { $0.lastUserViewTimeSec > $1.lastUserViewTimeSec }
        return records
    }

    /// 查询指定会话在 annotations 中的 plan_execute 编排模式标记（单文件直读，不扫全目录）
    public func isPlanExecute(for conversationId: String) -> Bool {
        guard !conversationId.isEmpty else { return false }
        return loadSingleAnnotation(for: conversationId)?.isPlanExecute ?? false
    }

    /// 从 antigravity_state.pbtxt 读取当前用户在发消息前预选的模型 ID（带 stat 指纹缓存）
    public func readPreselectedModelId() -> Int? {
        let stateURL = antigravityDir.appendingPathComponent("antigravity_state.pbtxt", isDirectory: false)
        guard let meta = FastFileStat.read(path: stateURL.path) else {
            preselectedModelCache.withLock { $0 = nil }
            return nil
        }
        if let hit = preselectedModelCache.withLock({ $0 }),
           hit.fileSize == meta.fileSize,
           abs(hit.mtimeSec - meta.mtimeSec) < 0.000_001 {
            return hit.modelId
        }
        guard let content = try? String(contentsOf: stateURL, encoding: .utf8) else {
            return nil
        }
        let parsed = Self.parsePreselectedModelId(fromStatePbtxt: content)
        let next = PreselectedModelCache(mtimeSec: meta.mtimeSec, fileSize: meta.fileSize, modelId: parsed)
        preselectedModelCache.withLock { $0 = next }
        return parsed
    }

    /// 从 Antigravity AXWebArea.AXURL 提取会话路由信号（/c/<id> 或空白新会话 /）
    public static func parseHostRouteSignal(fromAXURL rawURL: String) -> HostRouteSignal? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(),
              host == "127.0.0.1" || host == "localhost" else {
            return nil
        }
        let segments = components.path.split(separator: "/").map(String.init)
        if segments.isEmpty {
            return .blankNewConversation
        }
        if segments.count == 2,
           segments[0] == "c",
           ConversationSQLiteReader.isValidConversationId(segments[1]) {
            return .conversation(id: segments[1])
        }
        return nil
    }

    /// 综合 AXURL 精确路由信号、窗口标题、last_user_view_time 与 .db/.db-wal 修改时间推断当前活跃会话（路由直锁时 O(1) 单会话快路径）
    public func resolveActiveConversation(
        windowTitle: String? = nil,
        routeSignal: HostRouteSignal? = nil
    ) -> ResolvedActiveSession? {
        if let routeSignal {
            switch routeSignal {
            case .blankNewConversation:
                return nil
            case .conversation(let convId):
                return resolveConversationByIdFast(convId, preselectedModelId: readPreselectedModelId())
            }
        }

        let candidates = collectCandidates()
        let preselectedModel = readPreselectedModelId()
        guard !candidates.isEmpty else { return nil }
        if let rawWindowTitle = windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawWindowTitle.isEmpty,
           let matched = matchCandidateByWindowTitle(rawWindowTitle, candidates: candidates) {
            return ResolvedActiveSession(
                conversationId: matched.id,
                title: matched.displayTitle,
                matchedByWindowTitle: true,
                lastUserViewTimeSec: matched.viewTimeSec,
                dbModifiedTimeSec: matched.dbMtimeSec,
                preselectedModelId: preselectedModel,
                isPlanExecute: matched.isPlanExecute
            )
        }

        let pool = selectFallbackPool(from: candidates)
        guard let best = pool.max(by: Self.isLowerPriorityCandidate) else {
            return nil
        }

        return ResolvedActiveSession(
            conversationId: best.id,
            title: best.displayTitle,
            matchedByWindowTitle: false,
            lastUserViewTimeSec: best.viewTimeSec,
            dbModifiedTimeSec: best.dbMtimeSec,
            preselectedModelId: preselectedModel,
            isPlanExecute: best.isPlanExecute
        )
    }
}

// MARK: - 候选集合并内部类型与扩展

extension ActiveSessionResolver {
    struct SessionCandidate {
        var id: String
        var explicitTitle: String?
        var viewTimeSec: Double
        var dbMtimeSec: Double
        var hasDatabase: Bool
        var isArchived: Bool
        var isPlanExecute: Bool

        var displayTitle: String {
            if let explicitTitle, !explicitTitle.isEmpty {
                return explicitTitle
            }
            return String(id.prefix(8))
        }
    }

    static func isLowerPriorityCandidate(lhs: SessionCandidate, rhs: SessionCandidate) -> Bool {
        if abs(lhs.viewTimeSec - rhs.viewTimeSec) > 0.000_5 {
            return lhs.viewTimeSec < rhs.viewTimeSec
        }
        return lhs.dbMtimeSec < rhs.dbMtimeSec
    }
}

private extension ActiveSessionResolver {
    func selectFallbackPool(from candidates: [SessionCandidate]) -> [SessionCandidate] {
        let existingUnarchived = candidates.filter { $0.hasDatabase && !$0.isArchived }
        if !existingUnarchived.isEmpty { return existingUnarchived }
        let existingAny = candidates.filter(\.hasDatabase)
        if !existingAny.isEmpty { return existingAny }
        let unarchivedAny = candidates.filter { !$0.isArchived }
        if !unarchivedAny.isEmpty { return unarchivedAny }
        return candidates
    }

    func collectCandidates() -> [SessionCandidate] {
        var map: [String: SessionCandidate] = [:]
        let summaryTitles = SQLiteDatabaseHelper.readSummaryTitles(in: antigravityDir)

        for ann in loadAnnotations() {
            map[ann.conversationId] = SessionCandidate(
                id: ann.conversationId,
                explicitTitle: ann.title ?? summaryTitles[ann.conversationId],
                viewTimeSec: ann.lastUserViewTimeSec,
                dbMtimeSec: 0,
                hasDatabase: false,
                isArchived: ann.isArchived,
                isPlanExecute: ann.isPlanExecute
            )
        }

        let convDirPath = antigravityDir.appendingPathComponent("conversations", isDirectory: true).path
        guard let dbFiles = try? FileManager.default.contentsOfDirectory(atPath: convDirPath) else {
            return Array(map.values)
        }

        for file in dbFiles where file.hasSuffix(".db") {
            let convId = String(file.dropLast(3))
            guard ConversationSQLiteReader.isValidConversationId(convId) else { continue }
            let mtimeSec = max(
                FastFileStat.modificationSec(path: "\(convDirPath)/\(file)"),
                FastFileStat.modificationSec(path: "\(convDirPath)/\(file)-wal")
            )

            if var existing = map[convId] {
                existing.dbMtimeSec = mtimeSec
                existing.hasDatabase = true
                if existing.explicitTitle == nil {
                    existing.explicitTitle = summaryTitles[convId]
                }
                map[convId] = existing
            } else {
                map[convId] = SessionCandidate(
                    id: convId,
                    explicitTitle: summaryTitles[convId],
                    viewTimeSec: 0,
                    dbMtimeSec: mtimeSec,
                    hasDatabase: true,
                    isArchived: false,
                    isPlanExecute: false
                )
            }
        }

        return Array(map.values)
    }
}
