import Foundation

/// Codex Rollout JSONL 顶层事件类型分类
enum CodexJSONLLineType: Equatable, Sendable {
    case tokenUsageRecord
    case eventMsg
    case turnContext
    case responseItem
    case compacted
    case other
}

/// 行首轻量元数据摘要（纯字节扫描提取，避免为超大响应行分配整行 JSON 对象）
struct CodexLineHeadSummary: Equatable, Sendable {
    let timestamp: String?
    let type: CodexJSONLLineType
    let payloadType: String?
    let payloadRole: String?
    let payloadName: String?
    let payloadArguments: String?
}

extension CodexJSONLLineScanner {
    /// 从行首字节流提取顶层事件类型
    static func sniffLineType(in prefix: Data) -> CodexJSONLLineType {
        extractHeadSummary(from: prefix).type
    }

    /// 从行首前缀提取 `timestamp`、顶层 `type` 及 `payload` 浅层字段（忽略深层嵌套同名键）
    static func extractHeadSummary(from prefix: Data) -> CodexLineHeadSummary {
        var acc = HeadScanAccumulator()
        prefix.withUnsafeBytes { rawBuffer in
            guard let bytes = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            scanShallowJSONKeys(bytes: bytes, count: rawBuffer.count, into: &acc)
        }
        return CodexLineHeadSummary(
            timestamp: acc.timestamp,
            type: mapLineType(acc.topTypeRaw),
            payloadType: acc.payloadType,
            payloadRole: acc.payloadRole,
            payloadName: acc.payloadName,
            payloadArguments: acc.payloadArguments
        )
    }

    /// 在行首字节范围内提取指定键的字符串值（从 `offset` 起扫描）
    static func extractJSONStringField(_ key: String, in data: Data, startingAt offset: Int = 0) -> String? {
        guard offset >= 0, offset < data.count else { return nil }
        return data.withUnsafeBytes { rawBuffer in
            guard let bytes = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return nil }
            let count = rawBuffer.count
            var cursor = offset
            while cursor < count {
                guard bytes[cursor] == 0x22 else {
                    cursor += 1
                    continue
                }
                guard let (parsedKey, afterKey) = readJSONString(bytes: bytes, count: count, openingQuoteIndex: cursor) else {
                    return nil
                }
                cursor = afterKey
                skipJSONWhitespace(bytes: bytes, count: count, index: &cursor)
                guard cursor < count, bytes[cursor] == 0x3A else { continue }
                cursor += 1
                skipJSONWhitespace(bytes: bytes, count: count, index: &cursor)
                if parsedKey == key, cursor < count, bytes[cursor] == 0x22 {
                    return readJSONString(bytes: bytes, count: count, openingQuoteIndex: cursor)?.value
                }
            }
            return nil
        }
    }
}

private extension CodexJSONLLineScanner {
    struct HeadScanAccumulator {
        var timestamp: String?
        var topTypeRaw: String?
        var payloadType: String?
        var payloadRole: String?
        var payloadName: String?
        var payloadArguments: String?
        var depth = 0
        var insidePayload = false
        var payloadDepth = 0

        mutating func handleKeyValue(
            key: String,
            bytes: UnsafePointer<UInt8>,
            count: Int,
            cursor: inout Int
        ) {
            if depth == 1 {
                if key == "payload", cursor < count, bytes[cursor] == 0x7B {
                    insidePayload = true
                    payloadDepth = depth + 1
                    return
                }
                guard cursor < count, bytes[cursor] == 0x22,
                      let (val, afterVal) = readJSONString(bytes: bytes, count: count, openingQuoteIndex: cursor) else {
                    return
                }
                if key == "timestamp" {
                    timestamp = val
                } else if key == "type" {
                    topTypeRaw = val
                }
                cursor = afterVal
            } else if insidePayload && depth == payloadDepth {
                if (key == "input" || key == "arguments") && payloadArguments == nil,
                   cursor < count, bytes[cursor] == 0x22,
                   let (val, afterVal) = readJSONStringPrefix(
                       bytes: bytes, count: count, openingQuoteIndex: cursor, maxRawBytes: 1_024
                   ) {
                    payloadArguments = val
                    cursor = afterVal
                    return
                }
                guard cursor < count, bytes[cursor] == 0x22,
                      let (val, afterVal) = readJSONString(bytes: bytes, count: count, openingQuoteIndex: cursor) else {
                    return
                }
                assignPayloadField(key: key, value: val)
                cursor = afterVal
            }
        }

        private mutating func assignPayloadField(key: String, value: String) {
            if key == "type" && payloadType == nil {
                payloadType = value
            } else if key == "role" && payloadRole == nil {
                payloadRole = value
            } else if key == "name" && payloadName == nil {
                payloadName = value
            }
        }
    }

    static func scanShallowJSONKeys(
        bytes: UnsafePointer<UInt8>,
        count: Int,
        into acc: inout HeadScanAccumulator
    ) {
        var cursor = 0
        while cursor < count {
            let byte = bytes[cursor]
            if byte == 0x7B || byte == 0x5B {
                acc.depth += 1
                cursor += 1
            } else if byte == 0x7D || byte == 0x5D {
                if acc.insidePayload && acc.depth == acc.payloadDepth {
                    acc.insidePayload = false
                }
                acc.depth = max(0, acc.depth - 1)
                cursor += 1
            } else if byte == 0x22 {
                guard let (key, afterKey) = readJSONString(bytes: bytes, count: count, openingQuoteIndex: cursor) else {
                    break
                }
                cursor = afterKey
                skipJSONWhitespace(bytes: bytes, count: count, index: &cursor)
                guard cursor < count, bytes[cursor] == 0x3A else { continue }
                cursor += 1
                skipJSONWhitespace(bytes: bytes, count: count, index: &cursor)
                acc.handleKeyValue(key: key, bytes: bytes, count: count, cursor: &cursor)
            } else {
                cursor += 1
            }
        }
    }

    static func mapLineType(_ raw: String?) -> CodexJSONLLineType {
        switch raw {
        case "token_usage_record": return .tokenUsageRecord
        case "event_msg": return .eventMsg
        case "turn_context": return .turnContext
        case "response_item": return .responseItem
        case "compacted": return .compacted
        default: return .other
        }
    }

    static func skipJSONWhitespace(bytes: UnsafePointer<UInt8>, count: Int, index: inout Int) {
        while index < count {
            let b = bytes[index]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D {
                index += 1
            } else {
                break
            }
        }
    }

    static func readJSONString(
        bytes: UnsafePointer<UInt8>,
        count: Int,
        openingQuoteIndex: Int
    ) -> (value: String, nextIndex: Int)? {
        guard openingQuoteIndex < count, bytes[openingQuoteIndex] == 0x22 else { return nil }
        var cursor = openingQuoteIndex + 1
        var hasEscape = false
        while cursor < count {
            let b = bytes[cursor]
            if b == 0x5C {
                hasEscape = true
                cursor += 2
                continue
            }
            if b == 0x22 {
                let rawLen = cursor - (openingQuoteIndex + 1)
                let slicePtr = bytes.advanced(by: openingQuoteIndex + 1)
                if !hasEscape {
                    let str = String(bytes: UnsafeBufferPointer(start: slicePtr, count: rawLen), encoding: .utf8) ?? ""
                    return (str, cursor + 1)
                }
                return (decodeSimpleEscapes(Data(bytes: slicePtr, count: rawLen)), cursor + 1)
            }
            cursor += 1
        }
        return nil
    }

    /// 提取 JSON 字符串前缀，遇到行首预览截断或超过上限时安全裁切末尾转义与半截 UTF-8，并跳过余下字符串到闭合引号
    static func readJSONStringPrefix(
        bytes: UnsafePointer<UInt8>,
        count: Int,
        openingQuoteIndex: Int,
        maxRawBytes: Int
    ) -> (value: String, nextIndex: Int)? {
        guard openingQuoteIndex < count, bytes[openingQuoteIndex] == 0x22 else { return nil }
        let start = openingQuoteIndex + 1
        var cursor = start
        var hasEscape = false
        var captureEnd = start
        var reachedLimit = false

        while cursor < count {
            let byte = bytes[cursor]
            if byte == 0x5C {
                guard cursor + 1 < count else {
                    captureEnd = cursor
                    break
                }
                hasEscape = true
                cursor += 2
            } else if byte == 0x22 {
                captureEnd = cursor
                let rawLen = max(0, captureEnd - start)
                let decoded = decodeStringSlice(bytes.advanced(by: start), count: rawLen, hasEscape: hasEscape)
                return (decoded, cursor + 1)
            } else {
                cursor += 1
            }

            captureEnd = cursor
            if cursor - start >= maxRawBytes {
                reachedLimit = true
                break
            }
        }

        // 若因达到 maxRawBytes 提前截断，继续推进到闭合引号以便上层浅层扫描保持深度准确
        var nextIndex = cursor
        if reachedLimit {
            while nextIndex < count {
                if bytes[nextIndex] == 0x5C {
                    nextIndex += 2
                    continue
                }
                if bytes[nextIndex] == 0x22 {
                    nextIndex += 1
                    break
                }
                nextIndex += 1
            }
        }

        let safeLen = trimIncompleteTrailingUTF8(bytes.advanced(by: start), count: max(0, captureEnd - start))
        let decoded = decodeStringSlice(bytes.advanced(by: start), count: safeLen, hasEscape: hasEscape)
        return (decoded, min(count, nextIndex))
    }

    static func decodeStringSlice(_ slicePtr: UnsafePointer<UInt8>, count: Int, hasEscape: Bool) -> String {
        guard count > 0 else { return "" }
        if !hasEscape {
            return String(bytes: UnsafeBufferPointer(start: slicePtr, count: count), encoding: .utf8) ?? ""
        }
        return decodeSimpleEscapes(Data(bytes: slicePtr, count: count))
    }

    static func trimIncompleteTrailingUTF8(_ ptr: UnsafePointer<UInt8>, count: Int) -> Int {
        guard count > 0 else { return 0 }
        var len = count
        // 最多回退 3 字节以避开被 2KB 预览边界劈开的多字节 UTF-8 字符
        for _ in 0..<min(3, count) {
            if String(bytes: UnsafeBufferPointer(start: ptr, count: len), encoding: .utf8) != nil {
                return len
            }
            len -= 1
        }
        return max(0, len)
    }

    static func decodeSimpleEscapes(_ data: Data) -> String {
        var out: [UInt8] = []
        out.reserveCapacity(data.count)
        var i = 0
        let bytes = Array(data)
        while i < bytes.count {
            if bytes[i] == 0x5C, i + 1 < bytes.count {
                let next = bytes[i + 1]
                switch next {
                case 0x22, 0x5C, 0x2F: out.append(next)
                case 0x6E: out.append(0x0A)
                case 0x72: out.append(0x0D)
                case 0x74: out.append(0x09)
                default:
                    out.append(0x5C)
                    out.append(next)
                }
                i += 2
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return String(bytes: out, encoding: .utf8) ?? ""
    }
}
