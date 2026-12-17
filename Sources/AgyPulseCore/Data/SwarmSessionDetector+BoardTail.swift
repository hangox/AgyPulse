import Foundation

/// SwarmSessionDetector 的 `board.jsonl` 字节偏移增量 tail 与 `@target` 解析扩展
extension SwarmSessionDetector {
    private static let mentionRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "@([a-z0-9][a-z0-9_-]{0,23})\\b",
        options: [.caseInsensitive]
    )
    private static let allMentionRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "(?:^|[^a-zA-Z0-9_-])@all\\b",
        options: [.caseInsensitive]
    )
    private static let completionRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "\\b(?:done|passed)\\b",
        options: [.caseInsensitive]
    )

    func tailBoardEvents(
        at boardURL: URL,
        memberNames: Set<String>
    ) -> (events: [SwarmInteractionEvent], latestSeq: Int) {
        let path = boardURL.path
        guard let meta = FastFileStat.read(path: path) else {
            cacheLock.withLock { state in
                state.boardsByPath.removeValue(forKey: path)
                state.boardsLRU.removeAll { $0 == path }
            }
            return ([], 0)
        }

        let current = cacheLock.withLock { state -> CachedBoardEntry in
            if let existing = state.boardsByPath[path],
               existing.inode == meta.inode,
               meta.fileSize >= existing.byteOffset {
                return existing
            }
            return CachedBoardEntry(inode: meta.inode, byteOffset: 0, events: [], latestSeq: 0)
        }

        guard meta.fileSize > current.byteOffset else {
            return (current.events, current.latestSeq)
        }

        let delta = readBoardDelta(at: boardURL, offset: current.byteOffset, fileSize: meta.fileSize)
        var updated = current
        updated.byteOffset += delta.consumedBytes
        for lineData in delta.completeLines {
            if let event = parseBoardLine(lineData, memberNames: memberNames) {
                updated.events.append(event)
                updated.latestSeq = max(updated.latestSeq, event.seq)
            }
        }
        if updated.events.count > Self.maxRecentInteractions {
            updated.events.removeFirst(updated.events.count - Self.maxRecentInteractions)
        }

        let finalized = updated
        cacheLock.withLock { state in
            state.boardsByPath[path] = finalized
            state.boardsLRU.removeAll { $0 == path }
            state.boardsLRU.append(path)
            while state.boardsLRU.count > Self.maxCachedSwarms {
                let evicted = state.boardsLRU.removeFirst()
                state.boardsByPath.removeValue(forKey: evicted)
            }
        }
        return (finalized.events, finalized.latestSeq)
    }

    private func readBoardDelta(
        at boardURL: URL,
        offset: UInt64,
        fileSize: UInt64
    ) -> (completeLines: [Data], consumedBytes: UInt64) {
        guard let handle = try? FileHandle(forReadingFrom: boardURL) else {
            return ([], 0)
        }
        defer { try? handle.close() }

        do {
            try handle.seek(toOffset: offset)
            let bytesToRead = Int(min(fileSize - offset, UInt64(Int.max)))
            guard let chunk = try handle.read(upToCount: bytesToRead), !chunk.isEmpty else {
                return ([], 0)
            }

            let newline = UInt8(ascii: "\n")
            let endsWithNewline = chunk.last == newline
            var lines = chunk.split(separator: newline, omittingEmptySubsequences: true).map { Data($0) }
            if endsWithNewline {
                return (lines, UInt64(chunk.count))
            }

            if let tail = lines.last, (try? JSONSerialization.jsonObject(with: tail)) != nil {
                return (lines, UInt64(chunk.count))
            }

            // 末尾存在未换行且尚未写完的半行 JSON，保留指针等待下轮补齐
            _ = lines.popLast()
            guard let lastNewlineIndex = chunk.lastIndex(of: newline) else {
                return ([], 0)
            }
            let consumed = UInt64(chunk.distance(from: chunk.startIndex, to: lastNewlineIndex) + 1)
            return (lines, consumed)
        } catch {
            return ([], 0)
        }
    }

    private func parseBoardLine(_ lineData: Data, memberNames: Set<String>) -> SwarmInteractionEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
              let seq = obj["seq"] as? Int else {
            return nil
        }
        let sender = ((obj["agent"] as? String) ?? (obj["sender"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sender.isEmpty else { return nil }

        let text = (obj["text"] as? String) ?? ""
        let rawKind = (obj["kind"] as? String)?.lowercased() ?? ""
        let timestampSec = parseTimestampSec(obj["time"] ?? obj["timestamp"])
        let targets = extractMentionTargets(in: text, sender: sender, memberNames: memberNames)
        let hasAll = containsAllMention(in: text)

        let kind: SwarmInteractionKind
        if rawKind == "brief" {
            kind = .briefSpawn
        } else if hasAll {
            kind = .broadcastAll
        } else if !targets.isEmpty {
            kind = .directMessage
        } else {
            kind = .broadcast
        }

        let summaryText = extractCleanBoardSummary(text)

        return SwarmInteractionEvent(
            seq: seq,
            sender: sender,
            targets: targets,
            kind: kind,
            timestampSec: timestampSec,
            isCompletionHint: isCompletionMessage(text),
            summaryText: summaryText
        )
    }

    private func extractCleanBoardSummary(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        let firstLine = text
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init) ?? text
        let strippedMention: String
        if let regex = Self.mentionRegex {
            let fullRange = NSRange(location: 0, length: (firstLine as NSString).length)
            strippedMention = regex.stringByReplacingMatches(in: firstLine, range: fullRange, withTemplate: "")
        } else {
            strippedMention = firstLine
        }
        return ToolActionFormatter.cleanOneLine(strippedMention, maxLen: 24)
    }

    private func extractMentionTargets(
        in text: String,
        sender: String,
        memberNames: Set<String>
    ) -> [String] {
        guard let regex = Self.mentionRegex, !text.isEmpty else { return [] }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        var seen: Set<String> = []
        var result: [String] = []
        let loweredSender = sender.lowercased()
        let loweredLookup = Dictionary(
            memberNames.map { ($0.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        for match in matches where match.numberOfRanges > 1 {
            let token = nsText.substring(with: match.range(at: 1))
            let canonical = memberNames.contains(token) ? token : loweredLookup[token.lowercased()]
            guard let target = canonical, target.lowercased() != loweredSender else {
                continue
            }
            if seen.insert(target).inserted {
                result.append(target)
            }
        }
        return result
    }

    private func containsAllMention(in text: String) -> Bool {
        guard let regex = Self.allMentionRegex, !text.isEmpty else { return false }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.firstMatch(in: text, range: range) != nil
    }

    private func isCompletionMessage(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        if text.contains("完成") || text.contains("通过") || text.contains("验收") {
            return true
        }
        guard let regex = Self.completionRegex else { return false }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.firstMatch(in: text, range: range) != nil
    }

    private func parseTimestampSec(_ rawValue: Any?) -> Double {
        if let str = rawValue as? String,
           let parsed = TelemetryCopyFormatter.parseISO8601Date(str) {
            return parsed.timeIntervalSince1970
        }
        if let num = rawValue as? Double {
            return num > 1_000_000_000_000 ? num / 1000.0 : num
        }
        if let num = rawValue as? Int {
            let dbl = Double(num)
            return dbl > 1_000_000_000_000 ? dbl / 1000.0 : dbl
        }
        return 0
    }
}
