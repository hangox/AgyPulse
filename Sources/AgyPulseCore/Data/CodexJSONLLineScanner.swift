import Darwin
import Foundation

/// O(N) 流式 JSONL 行扫描器（memchr 查找换行 + 行首决策跳过超大无关行，消除 carry+chunk 二次拷贝）
enum CodexJSONLLineScanner {
    static let defaultChunkSize = 262_144
    static let headPreviewLimit = 2_048

    enum LineDecision: Equatable, Sendable {
        case keep(maxBytes: Int)
        case headOnly
        case skip
    }

    fileprivate struct StreamState {
        var lineBuffer = Data()
        var pendingByteCount: UInt64 = 0
        var decision: LineDecision?
        var wasTruncated = false
        var isSkippingRemainder = false

        var isContinuation: Bool {
            pendingByteCount > 0 || !lineBuffer.isEmpty || decision != nil
        }

        mutating func reset() {
            lineBuffer.removeAll(keepingCapacity: true)
            pendingByteCount = 0
            decision = nil
            wasTruncated = false
            isSkippingRemainder = false
        }

        mutating func appendSegment(
            _ segPtr: UnsafeRawPointer,
            count: Int,
            decide: (Data) -> LineDecision,
            isFinalSegment: Bool
        ) {
            if decision == nil {
                let take = appendCapped(segPtr, totalCount: count, cap: headPreviewLimit)
                let readyForDecision = isFinalSegment || lineBuffer.count >= headPreviewLimit
                guard readyForDecision, !lineBuffer.isEmpty else { return }
                let resolved = decide(lineBuffer)
                decision = resolved
                applyDecision(resolved, segPtr: segPtr, alreadyTook: take, totalCount: count)
                return
            }
            guard !isSkippingRemainder, count > 0 else {
                if count > 0 { wasTruncated = true }
                return
            }
            if case .keep(let maxBytes) = decision {
                _ = appendCapped(segPtr, totalCount: count, cap: max(1, maxBytes))
            } else {
                wasTruncated = true
                isSkippingRemainder = true
            }
        }

        private mutating func applyDecision(
            _ resolved: LineDecision,
            segPtr: UnsafeRawPointer,
            alreadyTook: Int,
            totalCount: Int
        ) {
            switch resolved {
            case .skip:
                lineBuffer.removeAll(keepingCapacity: true)
                isSkippingRemainder = true
            case .headOnly:
                if totalCount > alreadyTook {
                    wasTruncated = true
                }
                isSkippingRemainder = true
            case .keep(let maxBytes):
                let limit = max(1, maxBytes)
                if alreadyTook < totalCount && lineBuffer.count < limit {
                    let tailPtr = segPtr.advanced(by: alreadyTook)
                    _ = appendCapped(tailPtr, totalCount: totalCount - alreadyTook, cap: limit)
                } else if alreadyTook < totalCount {
                    wasTruncated = true
                    isSkippingRemainder = true
                }
                if lineBuffer.count > limit {
                    lineBuffer.removeLast(lineBuffer.count - limit)
                    wasTruncated = true
                    isSkippingRemainder = true
                }
            }
        }

        private mutating func appendCapped(_ ptr: UnsafeRawPointer, totalCount: Int, cap: Int) -> Int {
            guard totalCount > 0 else { return 0 }
            let needed = max(0, cap - lineBuffer.count)
            let take = min(totalCount, needed)
            if take > 0 {
                lineBuffer.append(ptr.assumingMemoryBound(to: UInt8.self), count: take)
            }
            if totalCount > take {
                wasTruncated = true
                isSkippingRemainder = true
            }
            return take
        }
    }

    /// 从指定偏移量开始顺序扫描完整 JSONL 行，仅在确认 `\n` 后推进并返回新的字节偏移量
    static func scanLines(
        atPath path: String,
        fromOffset: UInt64,
        fileSize: UInt64,
        chunkSize: Int = defaultChunkSize,
        decide: (Data) -> LineDecision,
        onLine: (Data, Bool) -> Void
    ) -> UInt64 {
        guard fromOffset < fileSize,
              let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else {
            return fromOffset
        }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: fromOffset)
        } catch {
            return fromOffset
        }

        let effectiveChunkSize = max(4_096, chunkSize)
        var consumedOffset = fromOffset
        var state = StreamState()
        state.lineBuffer.reserveCapacity(headPreviewLimit)

        while consumedOffset + state.pendingByteCount < fileSize {
            var reachedEOF = false
            autoreleasepool {
                guard let chunk = try? handle.read(upToCount: effectiveChunkSize), !chunk.isEmpty else {
                    reachedEOF = true
                    return
                }
                processChunk(
                    chunk,
                    state: &state,
                    consumedOffset: &consumedOffset,
                    decide: decide,
                    onLine: onLine
                )
            }
            if reachedEOF { break }
        }
        return consumedOffset
    }
}

private extension CodexJSONLLineScanner {
    static func processChunk(
        _ chunk: Data,
        state: inout StreamState,
        consumedOffset: inout UInt64,
        decide: (Data) -> LineDecision,
        onLine: (Data, Bool) -> Void
    ) {
        chunk.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.baseAddress else { return }
            let totalCount = rawBuffer.count
            var cursor = 0

            while cursor < totalCount {
                let remaining = totalCount - cursor
                if let nlPtr = Darwin.memchr(basePtr.advanced(by: cursor), 0x0A, remaining) {
                    let nlOffset = basePtr.distance(to: nlPtr)
                    handleNewlineFound(
                        segPtr: basePtr.advanced(by: cursor),
                        segmentLen: nlOffset - cursor,
                        state: &state,
                        consumedOffset: &consumedOffset,
                        decide: decide,
                        onLine: onLine
                    )
                    cursor = nlOffset + 1
                } else {
                    let remLen = totalCount - cursor
                    state.pendingByteCount += UInt64(remLen)
                    state.appendSegment(
                        basePtr.advanced(by: cursor),
                        count: remLen,
                        decide: decide,
                        isFinalSegment: false
                    )
                    cursor = totalCount
                }
            }
        }
    }

    // swiftlint:disable:next function_parameter_count
    static func handleNewlineFound(
        segPtr: UnsafeRawPointer,
        segmentLen: Int,
        state: inout StreamState,
        consumedOffset: inout UInt64,
        decide: (Data) -> LineDecision,
        onLine: (Data, Bool) -> Void
    ) {
        if !state.isContinuation {
            consumedOffset += UInt64(segmentLen + 1)
            guard segmentLen > 0 else { return }
            let previewData = Data(bytes: segPtr, count: min(segmentLen, headPreviewLimit))
            let decision = decide(previewData)
            emitSingleChunkLine(
                segPtr: segPtr,
                segmentLen: segmentLen,
                previewData: previewData,
                decision: decision,
                onLine: onLine
            )
            return
        }

        let totalLineBytes = state.pendingByteCount + UInt64(segmentLen + 1)
        state.appendSegment(segPtr, count: segmentLen, decide: decide, isFinalSegment: true)
        if let decision = state.decision, decision != .skip, !state.lineBuffer.isEmpty {
            onLine(state.lineBuffer, state.wasTruncated)
        }
        consumedOffset += totalLineBytes
        state.reset()
    }

    static func emitSingleChunkLine(
        segPtr: UnsafeRawPointer,
        segmentLen: Int,
        previewData: Data,
        decision: LineDecision,
        onLine: (Data, Bool) -> Void
    ) {
        switch decision {
        case .skip:
            return
        case .headOnly:
            onLine(previewData, segmentLen > headPreviewLimit)
        case .keep(let maxBytes):
            let limit = max(1, maxBytes)
            if segmentLen <= previewData.count && segmentLen <= limit {
                onLine(previewData, false)
            } else {
                onLine(Data(bytes: segPtr, count: min(segmentLen, limit)), segmentLen > limit)
            }
        }
    }
}
