import CoreFoundation
import Darwin
import Foundation

public struct CodexLiveRateLimitsResult: Equatable, Sendable {
    public let quotas: [QuotaBucket]
    public let fetchedAtSec: Double
    public let accountId: String?

    public init(quotas: [QuotaBucket], fetchedAtSec: Double, accountId: String?) {
        self.quotas = quotas
        self.fetchedAtSec = fetchedAtSec
        self.accountId = accountId
    }
}

public protocol CodexLiveQuotaFetching: Sendable {
    func fetchRateLimits(timeoutSec: TimeInterval) async -> CodexLiveRateLimitsResult?
}

public final class CodexAppServerQuotaClient: CodexLiveQuotaFetching, Sendable {
    private static let socketQueue = DispatchQueue(label: "AgyPulse.CodexAppServerQuotaClient", qos: .utility)

    public let socketURL: URL

    public convenience init(codexDir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")) {
        self.init(socketURL: codexDir.appendingPathComponent("app-server-control/app-server-control.sock"))
    }

    public init(socketURL: URL) {
        self.socketURL = socketURL
    }

    public func fetchRateLimits(timeoutSec: TimeInterval = 2.5) async -> CodexLiveRateLimitsResult? {
        guard timeoutSec.isFinite, timeoutSec > 0, !Task.isCancelled else { return nil }
        let deadline = DispatchTime.now() + min(timeoutSec, Double(Int32.max) / 1_000)
        return await withCheckedContinuation { continuation in
            Self.socketQueue.async {
                continuation.resume(returning: try? self.readRateLimits(deadline: deadline))
            }
        }
    }

    private func readRateLimits(deadline: DispatchTime) throws -> CodexLiveRateLimitsResult? {
        let initialize = """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":\
        {"name":"agypulse","title":"AgyPulse","version":"1.0.0"},"capabilities":{"experimentalApi":true}}}
        """
        let initialized = """
        {"jsonrpc":"2.0","method":"initialized","params":{}}
        """
        let read = """
        {"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}
        """
        let connection = try CodexQuotaWebSocket(url: socketURL, deadline: deadline)
        defer { close(connection.descriptor) }
        try connection.upgrade()
        try connection.sendText(initialize)
        _ = try connection.response(to: 1)
        try connection.sendText(initialized)
        try connection.sendText(read)
        let response = try connection.response(to: 2)
        try? connection.sendClose()
        guard let result = response as? [String: Any] else { return nil }
        let quotas = Self.parseQuotas(result)
        guard !quotas.isEmpty else { return nil }
        return CodexLiveRateLimitsResult(
            quotas: quotas, fetchedAtSec: Date().timeIntervalSince1970, accountId: result["accountId"] as? String
        )
    }

    private static func parseQuotas(_ result: [String: Any]) -> [QuotaBucket] {
        let primary = result["rateLimits"] as? [String: Any] ?? [:]
        let primaryBuckets = CodexRolloutParser.parseRateLimitBuckets(from: primary)
        let primaryID = primaryBuckets.isEmpty ? nil : (primary["limitId"] as? String ?? "codex")
        var windowsByGroup: [String: Set<String>] = [:]
        var quotas = primaryBuckets.filter { windowsByGroup[$0.group, default: []].insert($0.window).inserted }
        let limits = result["rateLimitsByLimitId"] as? [String: Any] ?? [:]
        let extraIDs = limits.keys.filter { $0 != "codex" }.sorted()
        for limitID in ["codex"] + extraIDs where limitID != primaryID {
            guard let limit = limits[limitID] as? [String: Any] else { continue }
            for var bucket in CodexRolloutParser.parseRateLimitBuckets(from: limit) {
                guard windowsByGroup[bucket.group, default: []].insert(bucket.window).inserted else { continue }
                // 独立额度使用自己的标识，避免不同配额组在界面和历史对比中共用同一个桶 ID。
                if limitID != "codex" || primaryID != nil {
                    bucket.id = "\(limitID)/\(bucket.id)"
                }
                quotas.append(bucket)
            }
        }
        return quotas
    }
}

private final class CodexQuotaWebSocket {
    private enum ConnectionError: Error {
        case failed
    }

    private struct Frame {
        let opcode: UInt8
        let final: Bool
        let payload: Data
    }

    private static let maxHeaderBytes = 16 * 1_024
    private static let maxMessageBytes = 8 * 1_024 * 1_024
    private static let headerEnd = Data([13, 10, 13, 10])

    let descriptor: Int32
    private let deadline: DispatchTime
    private var buffer = Data()
    private var receiveBuffer = [UInt8](repeating: 0, count: 4_096)

    init(url: URL, deadline: DispatchTime) throws {
        self.deadline = deadline
        let path = url.path.utf8
        var address = sockaddr_un()
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard DispatchTime.now() < deadline, url.isFileURL, !path.isEmpty, path.count < capacity, !path.contains(0),
              FileManager.default.fileExists(atPath: url.path) else { throw ConnectionError.failed }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }

        let socketFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard socketFD >= 0 else { throw ConnectionError.failed }
        do {
            try Self.connect(socketFD, address: &address, deadline: deadline)
        } catch {
            close(socketFD)
            throw error
        }
        descriptor = socketFD
    }

    func upgrade() throws {
        let key = Data(Self.randomBytes(16)).base64EncodedString()
        let request = [
            "GET /rpc HTTP/1.1", "Host: localhost", "Upgrade: websocket", "Connection: Upgrade",
            "Sec-WebSocket-Key: \(key)", "Sec-WebSocket-Version: 13", "", ""
        ].joined(separator: "\r\n")
        try write(Data(request.utf8))
        while buffer.range(of: Self.headerEnd) == nil {
            guard buffer.count < Self.maxHeaderBytes else { throw ConnectionError.failed }
            try receive()
        }
        guard let end = buffer.range(of: Self.headerEnd),
              end.lowerBound - buffer.startIndex < Self.maxHeaderBytes,
              let header = String(data: buffer[..<end.lowerBound], encoding: .utf8),
              let status = header.components(separatedBy: "\r\n").first?.split(separator: " "),
              status.first == "HTTP/1.1", status.dropFirst().first == "101" else { throw ConnectionError.failed }
        buffer.removeFirst(end.upperBound - buffer.startIndex)
    }

    func sendText(_ text: String) throws {
        try sendFrame(opcode: 0x1, payload: Data(text.utf8))
    }

    func sendClose() throws {
        try sendFrame(opcode: 0x8, payload: Data([0x03, 0xE8]))
    }

    func response(to id: Int) throws -> Any {
        while DispatchTime.now() < deadline {
            let text = try readText()
            guard String(data: text, encoding: .utf8) != nil,
                  let message = try JSONSerialization.jsonObject(with: text) as? [String: Any] else {
                throw ConnectionError.failed
            }
            guard message["method"] == nil,
                  let responseID = message["id"] as? NSNumber,
                  CFGetTypeID(responseID) != CFBooleanGetTypeID(),
                  responseID.compare(NSNumber(value: id)) == .orderedSame else { continue }
            guard message["error"] == nil, let result = message["result"] else { throw ConnectionError.failed }
            return result
        }
        throw ConnectionError.failed
    }

    private func readText() throws -> Data {
        var fragments: Data?
        while DispatchTime.now() < deadline {
            let frame = try readFrame()
            switch frame.opcode {
            case 0x0:
                guard var pending = fragments, pending.count + frame.payload.count <= Self.maxMessageBytes else {
                    throw ConnectionError.failed
                }
                fragments = nil
                pending.append(frame.payload)
                if frame.final { return pending }
                fragments = pending
            case 0x1:
                guard fragments == nil else { throw ConnectionError.failed }
                if frame.final { return frame.payload }
                fragments = frame.payload
            case 0x8...0xA:
                try handleControlFrame(frame)
            default:
                throw ConnectionError.failed
            }
        }
        throw ConnectionError.failed
    }

    private func handleControlFrame(_ frame: Frame) throws {
        if frame.opcode == 0x8 {
            try sendFrame(opcode: 0x8, payload: frame.payload)
            throw ConnectionError.failed
        }
        if frame.opcode == 0x9 {
            try sendFrame(opcode: 0xA, payload: frame.payload)
        }
    }

    private func readFrame() throws -> Frame {
        let header = [UInt8](try read(2))
        let opcode = header[0] & 0x0F
        let final = header[0] & 0x80 != 0
        let lengthCode = header[1] & 0x7F
        guard header[0] & 0x70 == 0, header[1] & 0x80 == 0 else { throw ConnectionError.failed }
        if opcode >= 0x8, !final || lengthCode > 125 { throw ConnectionError.failed }
        let length = try payloadLength(lengthCode)
        return Frame(opcode: opcode, final: final, payload: try read(length))
    }

    private func payloadLength(_ code: UInt8) throws -> Int {
        guard code >= 126 else { return Int(code) }
        let extended = try read(code == 126 ? 2 : 8)
        let length = extended.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let minimum = code == 126 ? 126 : 65_536
        guard length >= minimum, length <= Self.maxMessageBytes else { throw ConnectionError.failed }
        return Int(length)
    }

    private func sendFrame(opcode: UInt8, payload: Data) throws {
        var frame = Data([0x80 | opcode])
        switch payload.count {
        case 0...125:
            frame.append(0x80 | UInt8(payload.count))
        case 126...65_535:
            frame.append(0xFE)
            withUnsafeBytes(of: UInt16(payload.count).bigEndian) { frame.append(contentsOf: $0) }
        default:
            frame.append(0xFF)
            withUnsafeBytes(of: UInt64(payload.count).bigEndian) { frame.append(contentsOf: $0) }
        }
        let mask = Self.randomBytes(4)
        frame.append(contentsOf: mask)
        frame.append(contentsOf: payload.enumerated().map { $0.element ^ mask[$0.offset % mask.count] })
        try write(frame)
    }

    private static func randomBytes(_ count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    }

    private func read(_ count: Int) throws -> Data {
        while buffer.count < count {
            try receive()
        }
        let data = Data(buffer.prefix(count))
        buffer.removeFirst(count)
        return data
    }

    private func receive() throws {
        while true {
            try Self.wait(descriptor, for: POLLIN, until: deadline)
            let count = receiveBuffer.withUnsafeMutableBytes { recv(descriptor, $0.baseAddress, $0.count, 0) }
            if count > 0 {
                buffer.append(contentsOf: receiveBuffer.prefix(count))
                return
            }
            guard count < 0, errno == EINTR || errno == EAGAIN else { throw ConnectionError.failed }
        }
    }

    private func write(_ data: Data) throws {
        try data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                try Self.wait(descriptor, for: POLLOUT, until: deadline)
                let count = send(descriptor, bytes.baseAddress?.advanced(by: sent), bytes.count - sent, 0)
                if count > 0 {
                    sent += count
                } else if count == 0 || (errno != EINTR && errno != EAGAIN) {
                    throw ConnectionError.failed
                }
            }
        }
    }

    private static func configureTimeouts(_ socketFD: Int32, deadline: DispatchTime) throws {
        let nanos = try Self.remainingNanos(until: deadline)
        let micros = min((nanos + 999) / 1_000, 60_000_000)
        var timeout = timeval(tv_sec: Int(micros / 1_000_000), tv_usec: Int32(micros % 1_000_000))
        let size = socklen_t(MemoryLayout<timeval>.size)
        for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
            guard setsockopt(socketFD, SOL_SOCKET, option, &timeout, size) == 0 else { throw ConnectionError.failed }
        }
    }

    private static func remainingNanos(until deadline: DispatchTime) throws -> UInt64 {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now < deadline.uptimeNanoseconds else { throw ConnectionError.failed }
        return deadline.uptimeNanoseconds - now
    }

    private static func connect(_ socketFD: Int32, address: inout sockaddr_un, deadline: DispatchTime) throws {
        var enabled: Int32 = 1
        let optionSize = socklen_t(MemoryLayout<Int32>.size)
        let flags = fcntl(socketFD, F_GETFL)
        guard flags >= 0, fcntl(socketFD, F_SETFL, flags | O_NONBLOCK) == 0,
              fcntl(socketFD, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(socketFD, SOL_SOCKET, SO_NOSIGPIPE, &enabled, optionSize) == 0 else {
            throw ConnectionError.failed
        }
        // 连接前设置收发选项，之后用 poll 共用截止时间，并在对端关闭后读完已入队的数据。
        try configureTimeouts(socketFD, deadline: deadline)
        let size = socklen_t(address.sun_len)
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(socketFD, $0, size) }
        }
        if status != 0 {
            guard errno == EINPROGRESS || errno == EINTR else { throw ConnectionError.failed }
            try wait(socketFD, for: POLLOUT, until: deadline)
            var socketError: Int32 = 0
            var size = optionSize
            guard getsockopt(socketFD, SOL_SOCKET, SO_ERROR, &socketError, &size) == 0, socketError == 0 else {
                throw ConnectionError.failed
            }
        }
    }

    private static func wait(_ socketFD: Int32, for events: Int32, until deadline: DispatchTime) throws {
        var event = pollfd(fd: socketFD, events: Int16(events), revents: 0)
        while true {
            let nanos = try remainingNanos(until: deadline)
            let millis = Int32(min((nanos + 999_999) / 1_000_000, UInt64(Int32.max)))
            let ready = poll(&event, 1, millis)
            if ready > 0 { return }
            guard ready < 0, errno == EINTR else { throw ConnectionError.failed }
        }
    }
}
