import Foundation

/// Protobuf Wire 格式单字段值枚举（零第三方依赖）
public enum ProtobufWireValue: Equatable, Sendable {
    /// WireType 0: 变长无符号整数
    case varint(UInt64)
    /// WireType 1: 固定 64 位字节块
    case fixed64(Data)
    /// WireType 2: 长度前缀字节序列（字符串、嵌套消息或打包数组）
    case lengthDelimited(Data)
    /// WireType 5: 固定 32 位字节块
    case fixed32(Data)
}

/// 解码后的 Protobuf 字段表，保留同一字段编号的多次出现顺序
public struct ProtobufMessage: Equatable, Sendable {
    public let fields: [Int: [ProtobufWireValue]]

    public init(fields: [Int: [ProtobufWireValue]] = [:]) {
        self.fields = fields
    }

    /// 读取指定字段首个 Varint 原始值
    public func firstVarint(_ fieldNumber: Int) -> UInt64? {
        guard let values = fields[fieldNumber] else { return nil }
        for item in values {
            if case let .varint(raw) = item {
                return raw
            }
        }
        return nil
    }

    /// 读取指定字段首个 Varint 并转为 Int（缺失时返回 0，对齐 main.mjs getVarint）
    public func getVarint(_ fieldNumber: Int) -> Int {
        guard let raw = firstVarint(fieldNumber) else { return 0 }
        return Int(truncatingIfNeeded: Int64(bitPattern: raw))
    }

    /// 读取指定字段首个 Varint 并解释为有符号 Int64
    public func getInt64(_ fieldNumber: Int) -> Int64 {
        guard let raw = firstVarint(fieldNumber) else { return 0 }
        return Int64(bitPattern: raw)
    }

    /// 读取指定字段首个 ZigZag 编码有符号整数（sint32 / sint64）
    public func getZigZagInt64(_ fieldNumber: Int) -> Int64 {
        guard let raw = firstVarint(fieldNumber) else { return 0 }
        return ProtobufWireDecoder.decodeZigZag(raw)
    }

    /// 读取指定字段首个 Length-Delimited 原始字节块
    public func getData(_ fieldNumber: Int) -> Data? {
        guard let values = fields[fieldNumber] else { return nil }
        for item in values {
            if case let .lengthDelimited(subData) = item {
                return subData
            }
        }
        return nil
    }

    /// 读取指定字段所有 repeated Length-Delimited 字节块列表
    public func getDataList(_ fieldNumber: Int) -> [Data] {
        guard let values = fields[fieldNumber] else { return [] }
        var result: [Data] = []
        result.reserveCapacity(values.count)
        for item in values {
            if case let .lengthDelimited(subData) = item {
                result.append(subData)
            }
        }
        return result
    }

    /// 读取指定字段首个 UTF-8 字符串（遇到非法字节做容错替换，对齐 JS TextDecoder）
    public func getString(_ fieldNumber: Int) -> String {
        guard let rawData = getData(fieldNumber) else { return "" }
        return SQLiteDatabaseHelper.lossyUTF8String(from: rawData)
    }

    /// 读取并递归解析指定字段首个嵌套子消息
    public func getSubmessage(_ fieldNumber: Int) -> ProtobufMessage? {
        guard let rawData = getData(fieldNumber) else { return nil }
        return ProtobufWireDecoder.decode(rawData)
    }
}

/// 轻量级零依赖 Protobuf Wire-format 解码器与数值舍入工具
public enum ProtobufWireDecoder {
    /// 解码二进制缓冲区为字段映射表；遇到截断或未知 WireType 时安全终止，绝不越界崩溃
    public static func decode(_ data: Data) -> ProtobufMessage {
        guard !data.isEmpty else { return ProtobufMessage() }
        var result: [Int: [ProtobufWireValue]] = [:]

        data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            let count = bytes.count
            var offset = 0

            while offset < count {
                guard let tag = readVarint(bytes: bytes, count: count, offset: &offset) else {
                    break
                }
                let fieldNumber = Int(tag >> 3)
                let wireType = Int(tag & 0x07)
                if fieldNumber <= 0 {
                    break
                }

                guard let wireValue = readWireValue(
                    wireType: wireType,
                    data: data,
                    bytes: bytes,
                    count: count,
                    offset: &offset
                ) else {
                    break
                }
                result[fieldNumber, default: []].append(wireValue)
            }
        }

        return ProtobufMessage(fields: result)
    }

    /// 解码 ZigZag 有符号整数
    public static func decodeZigZag(_ raw: UInt64) -> Int64 {
        let shifted = raw >> 1
        let mask = 0 &- (raw & 1)
        return Int64(bitPattern: shifted ^ mask)
    }

    /// 解析 google.protobuf.Timestamp 子消息（Field 1: seconds, Field 2: nanos）为浮点秒
    public static func parseTimestamp(from data: Data?) -> Double {
        guard let data, !data.isEmpty else { return 0 }
        let msg = decode(data)
        let seconds = msg.getInt64(1)
        let nanos = msg.getInt64(2)
        return Double(seconds) + Double(nanos) / 1_000_000_000.0
    }

    /// 对齐 JavaScript Number(val.toFixed(1)) 的一位小数舍入
    public static func roundTo1(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return (value * 10.0).rounded(.toNearestOrAwayFromZero) / 10.0
    }

    /// 对齐 JavaScript Number(val.toFixed(2)) 的两位小数舍入
    public static func roundTo2(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return (value * 100.0).rounded(.toNearestOrAwayFromZero) / 100.0
    }

    private static func readVarint(
        bytes: UnsafeBufferPointer<UInt8>,
        count: Int,
        offset: inout Int
    ) -> UInt64? {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        var consumed = 0

        while offset < count {
            let byte = bytes[offset]
            offset += 1
            consumed += 1
            if shift < 64 {
                value |= UInt64(byte & 0x7F) << shift
            }
            if (byte & 0x80) == 0 {
                return value
            }
            shift += 7
            // 标准 64-bit Varint 最多占用 10 字节，超过说明数据损坏
            if consumed >= 10 {
                return nil
            }
        }
        return nil
    }

    private static func readWireValue(
        wireType: Int,
        data: Data,
        bytes: UnsafeBufferPointer<UInt8>,
        count: Int,
        offset: inout Int
    ) -> ProtobufWireValue? {
        switch wireType {
        case 0:
            guard let val = readVarint(bytes: bytes, count: count, offset: &offset) else {
                return nil
            }
            return .varint(val)
        case 1:
            guard offset + 8 <= count else { return nil }
            let start = data.startIndex + offset
            let slice = Data(data[start ..< start + 8])
            offset += 8
            return .fixed64(slice)
        case 2:
            guard let rawLen = readVarint(bytes: bytes, count: count, offset: &offset) else {
                return nil
            }
            let remaining = count - offset
            guard rawLen <= UInt64(remaining) else { return nil }
            let length = Int(rawLen)
            let start = data.startIndex + offset
            let slice = Data(data[start ..< start + length])
            offset += length
            return .lengthDelimited(slice)
        case 5:
            guard offset + 4 <= count else { return nil }
            let start = data.startIndex + offset
            let slice = Data(data[start ..< start + 4])
            offset += 4
            return .fixed32(slice)
        default:
            return nil
        }
    }
}
