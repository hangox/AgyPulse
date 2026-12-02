import Foundation

/// ActiveSessionResolver 单会话 O(1) 直读快路径、窗口标题交叉匹配与后缀归一化扩展
extension ActiveSessionResolver {
    func readOrReuseAnnotationSlot(
        fileURL: URL,
        conversationId convId: String,
        cachedSlot: CachedAnnotationSlot?
    ) -> CachedAnnotationSlot? {
        readOrReuseAnnotationSlot(
            filePath: fileURL.path,
            conversationId: convId,
            cachedSlot: cachedSlot
        )
    }

    func readOrReuseAnnotationSlot(
        filePath: String,
        conversationId convId: String,
        cachedSlot: CachedAnnotationSlot?
    ) -> CachedAnnotationSlot? {
        guard let meta = FastFileStat.read(path: filePath) else {
            return nil
        }
        let fileSize = Int(clamping: meta.fileSize)
        if let hit = cachedSlot, hit.fileSize == fileSize, abs(hit.mtimeSec - meta.mtimeSec) < 0.000_001 {
            return hit
        }
        return autoreleasepool {
            let fileURL = URL(fileURLWithPath: filePath, isDirectory: false)
            guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return nil }
            let parsed = Self.parseAnnotationPbtxt(text, conversationId: convId)
            return CachedAnnotationSlot(mtimeSec: meta.mtimeSec, fileSize: fileSize, record: parsed)
        }
    }

    func loadSingleAnnotation(for conversationId: String) -> AnnotationRecord? {
        guard ConversationSQLiteReader.isValidConversationId(conversationId) else { return nil }
        let filePath = antigravityDir
            .appendingPathComponent("annotations", isDirectory: true)
            .appendingPathComponent("\(conversationId).pbtxt", isDirectory: false)
            .path
        let cachedSlot = annotationCache.withLock { $0[conversationId] }
        guard let slot = readOrReuseAnnotationSlot(
            filePath: filePath,
            conversationId: conversationId,
            cachedSlot: cachedSlot
        ) else {
            annotationCache.withLock { _ = $0.removeValue(forKey: conversationId) }
            return nil
        }
        annotationCache.withLock { $0[conversationId] = slot }
        return slot.record
    }

    func resolveConversationByIdFast(
        _ convId: String,
        preselectedModelId: Int?
    ) -> ResolvedActiveSession {
        let ann = loadSingleAnnotation(for: convId)
        let explicitTitle: String? = if let annTitle = ann?.title, !annTitle.isEmpty {
            annTitle
        } else {
            SQLiteDatabaseHelper.readSummaryTitles(in: antigravityDir)[convId]
        }
        let resolvedTitle = (explicitTitle?.isEmpty == false) ? explicitTitle! : String(convId.prefix(8))

        let dbMtimeSec: Double
        if ConversationSQLiteReader.isValidConversationId(convId) {
            let convPath = antigravityDir.appendingPathComponent("conversations", isDirectory: true).path
            dbMtimeSec = max(
                FastFileStat.modificationSec(path: "\(convPath)/\(convId).db"),
                FastFileStat.modificationSec(path: "\(convPath)/\(convId).db-wal")
            )
        } else {
            dbMtimeSec = 0
        }

        return ResolvedActiveSession(
            conversationId: convId,
            title: resolvedTitle,
            matchedByWindowTitle: true,
            lastUserViewTimeSec: ann?.lastUserViewTimeSec ?? 0,
            dbModifiedTimeSec: dbMtimeSec,
            preselectedModelId: preselectedModelId,
            isPlanExecute: ann?.isPlanExecute ?? false
        )
    }

    func matchCandidateByWindowTitle(
        _ windowTitle: String,
        candidates: [SessionCandidate]
    ) -> SessionCandidate? {
        let variants = titleVariants(from: windowTitle)
        let normalizedWin = variants.last ?? windowTitle
        let titled = candidates.filter { ($0.explicitTitle?.isEmpty == false) }
        guard !titled.isEmpty else { return nil }

        // 优先在存在真实 SQLite 库 (.db) 的候选中匹配，避免误中仅有 annotation / 旧 .pb 的记录
        let withDatabase = titled.filter(\.hasDatabase)
        if let matchedWithDb = matchBestTitleCandidate(
            windowTitle: windowTitle,
            variants: variants,
            normalizedWin: normalizedWin,
            among: withDatabase
        ) {
            return matchedWithDb
        }

        let withoutDatabase = titled.filter { !$0.hasDatabase }
        return matchBestTitleCandidate(
            windowTitle: windowTitle,
            variants: variants,
            normalizedWin: normalizedWin,
            among: withoutDatabase
        )
    }

    private func matchBestTitleCandidate(
        windowTitle: String,
        variants: [String],
        normalizedWin: String,
        among candidates: [SessionCandidate]
    ) -> SessionCandidate? {
        guard !candidates.isEmpty else { return nil }

        let exactMatches = candidates.filter { item in
            guard let itemTitle = item.explicitTitle else { return false }
            return variants.contains { $0.caseInsensitiveCompare(itemTitle) == .orderedSame }
        }
        if let bestExact = exactMatches.max(by: Self.isLowerPriorityCandidate) {
            return bestExact
        }

        let substringMatches = candidates.filter { item in
            guard let itemTitle = item.explicitTitle, itemTitle.count >= 2 else { return false }
            return normalizedWin.localizedCaseInsensitiveContains(itemTitle)
                || windowTitle.localizedCaseInsensitiveContains(itemTitle)
        }
        return substringMatches.max { lhs, rhs in
            let lenL = lhs.explicitTitle?.count ?? 0
            let lenR = rhs.explicitTitle?.count ?? 0
            if lenL != lenR { return lenL < lenR }
            return Self.isLowerPriorityCandidate(lhs: lhs, rhs: rhs)
        }
    }

    private func titleVariants(from raw: String) -> [String] {
        let strippedApp = normalizeWindowTitle(raw)
        var variants = [raw]
        if strippedApp != raw {
            variants.append(strippedApp)
        }
        if let sepRange = strippedApp.range(of: " - ", options: .backwards) {
            let sessionPart = String(strippedApp[..<sepRange.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !sessionPart.isEmpty && !variants.contains(sessionPart) {
                variants.append(sessionPart)
            }
        }
        return variants
    }

    private func normalizeWindowTitle(_ raw: String) -> String {
        let suffixes = [" — Antigravity", " - Antigravity", " · Antigravity"]
        for suffix in suffixes where raw.hasSuffix(suffix) {
            return String(raw.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw
    }
}
