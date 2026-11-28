import Foundation

/// ActiveSessionResolver 单会话 O(1) 直读快路径、窗口标题交叉匹配与后缀归一化扩展
extension ActiveSessionResolver {
    func readOrReuseAnnotationSlot(
        fileURL: URL,
        conversationId convId: String,
        cachedSlot: CachedAnnotationSlot?
    ) -> CachedAnnotationSlot? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path) else {
            return nil
        }
        let mtimeSec = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let fileSize = (attrs[.size] as? NSNumber)?.intValue ?? 0
        if let hit = cachedSlot, hit.fileSize == fileSize, abs(hit.mtimeSec - mtimeSec) < 0.000_001 {
            return hit
        }
        return autoreleasepool {
            guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return nil }
            let parsed = Self.parseAnnotationPbtxt(text, conversationId: convId)
            return CachedAnnotationSlot(mtimeSec: mtimeSec, fileSize: fileSize, record: parsed)
        }
    }

    func loadSingleAnnotation(for conversationId: String) -> AnnotationRecord? {
        guard ConversationSQLiteReader.isValidConversationId(conversationId) else { return nil }
        let fileURL = antigravityDir
            .appendingPathComponent("annotations")
            .appendingPathComponent("\(conversationId).pbtxt")
        let cachedSlot = annotationCache.withLock { $0[conversationId] }
        guard let slot = readOrReuseAnnotationSlot(
            fileURL: fileURL,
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
            let convDir = antigravityDir.appendingPathComponent("conversations")
            let dbURL = convDir.appendingPathComponent("\(convId).db")
            let walURL = convDir.appendingPathComponent("\(convId).db-wal")
            dbMtimeSec = max(
                SQLiteDatabaseHelper.fileModificationSec(dbURL),
                SQLiteDatabaseHelper.fileModificationSec(walURL)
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

        let exactMatches = titled.filter { item in
            guard let itemTitle = item.explicitTitle else { return false }
            return variants.contains { $0.caseInsensitiveCompare(itemTitle) == .orderedSame }
        }
        if let bestExact = exactMatches.max(by: Self.isLowerPriorityCandidate) {
            return bestExact
        }

        let substringMatches = titled.filter { item in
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
