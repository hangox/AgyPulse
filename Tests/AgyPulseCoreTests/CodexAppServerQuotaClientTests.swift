import CryptoKit
import Darwin
import Foundation
import XCTest

@testable import AgyPulseCore

@MainActor
final class CodexAppServerQuotaClientTests: XCTestCase {
    func testReadsWeeklyAndFiveHourQuotas() async throws {
        let startedAt = Date().timeIntervalSince1970
        let fetched = try await QuotaMockSocket.fetch { peer in
            // 将 Ping 和升级响应一并发送，确认客户端保留了 HTTP 头后的首帧。
            try peer.handshake(coalescedPing: Data([0x01, 0x7F]))
            try peer.expectQuotaRequest()
            try peer.write(peer.frame(Data(Self.primaryResponse.utf8)))
        }
        let result = try XCTUnwrap(fetched)
        XCTAssertEqual(result.accountId, "account-test")
        XCTAssertEqual(result.quotas.map(\.window), ["weekly", "5h"])
        XCTAssertEqual(result.quotas.map(\.remainingPct), [40, 84.5])
        XCTAssertEqual(result.quotas.map(\.group), ["ChatGPT", "ChatGPT"])
        XCTAssertTrue(result.quotas.allSatisfy { $0.resetTime != nil })
        XCTAssertGreaterThanOrEqual(result.fetchedAtSec, startedAt)
        XCTAssertLessThanOrEqual(result.fetchedAtSec, Date().timeIntervalSince1970)
    }

    func testReassemblesExtendedFramesAndRepliesToPingWithMaskedPong() async throws {
        let fetched = try await QuotaMockSocket.fetch { peer in
            try peer.handshake()
            try peer.expectQuotaRequest()

            let notice = peer.frame(Data(#"{"method":"account/rateLimits/updated","params":{}}"#.utf8))
            let unrelated = peer.frame(Data(#"{"jsonrpc":"2.0","id":99,"error":{"code":-1}}"#.utf8))
            let padding = String(repeating: " ", count: 70_000)
            let response = Data((Self.primaryResponse + padding).utf8)
            let ping = Data([0x01, 0x80, 0xFF])
            try peer.write(notice + unrelated + peer.frame(Data(response.prefix(160)), final: false))
            try peer.write(peer.frame(ping, opcode: 0x9))
            try peer.expectPong(ping)
            try peer.write(peer.frame(Data(response.dropFirst(160)), opcode: 0x0))
        }
        XCTAssertEqual(fetched?.accountId, "account-test")
        XCTAssertEqual(fetched?.quotas.map(\.window), ["weekly", "5h"])
    }

    func testFallsBackToCodexAndMergesIndependentLimitsWithoutDuplicates() async throws {
        let response = """
        {"id":2,"result":{"rateLimitsByLimitId":{
          "aaa-copy":{"primary":{"usedPercent":70,"windowDurationMins":10080}},
          "codex":{"primary":{"usedPercent":20,"windowDurationMins":10080}},
          "gpt-5":{"limitName":"gpt-5","primary":{"usedPercent":50,"windowDurationMins":10080}}
        }}}
        """
        let fetched = try await fetchResponse(response)
        let result = try XCTUnwrap(fetched)
        XCTAssertNil(result.accountId)
        XCTAssertEqual(result.quotas.map(\.group), ["ChatGPT", "ChatGPT (gpt-5)"])
        XCTAssertEqual(result.quotas.map(\.window), ["weekly", "weekly"])
        XCTAssertEqual(result.quotas.map(\.remainingPct), [80, 50])
        XCTAssertEqual(Set(result.quotas.map(\.id)).count, 2)
    }

    func testUsesFirstValidLimitWhenPrimaryIsEmptyAndCodexIsUnavailable() async throws {
        let response = """
        {"id":2,"result":{"rateLimits":{},"rateLimitsByLimitId":{
          "aaa-empty":{}, "gpt-5":{"limitName":"gpt-5","primary":{"usedPercent":25,"windowDurationMins":300}}
        }}}
        """
        let result = try await fetchResponse(response)
        XCTAssertEqual(result?.quotas.map(\.window), ["5h"])
        XCTAssertEqual(result?.quotas.map(\.remainingPct), [75])
    }

    func testPrefersPrimaryAndStillMergesIndependentLimits() async throws {
        let response = """
        {"id":2,"result":{
          "rateLimits":{"primary":{"usedPercent":20,"windowDurationMins":10080}},
          "rateLimitsByLimitId":{
            "codex":{"primary":{"usedPercent":70,"windowDurationMins":10080}},
            "gpt-5":{"limitName":"gpt-5","secondary":{"usedPercent":50,"windowDurationMins":300}}
          }
        }}
        """
        let result = try await fetchResponse(response)
        XCTAssertEqual(result?.quotas.map(\.window), ["weekly", "5h"])
        XCTAssertEqual(result?.quotas.map(\.remainingPct), [80, 50])
    }

    func testReturnsNilForMissingSocket() async {
        let client = CodexAppServerQuotaClient(socketURL: QuotaMockSocket.makeURL())
        let result = await client.fetchRateLimits()
        XCTAssertNil(result)
    }

    func testReturnsNilForRejectedUpgrade() async throws {
        let result = try await QuotaMockSocket.fetch { peer in
            _ = try peer.readUpgradeRequest()
            try peer.write(Data("HTTP/1.1 403 Forbidden 101\r\nContent-Length: 0\r\n\r\n".utf8))
            XCTAssertTrue(try peer.sawEOF())
        }
        XCTAssertNil(result)
    }

    func testReturnsNilWhenServerDoesNotAnswerQuotaRequest() async throws {
        let startedAt = ContinuousClock.now
        let result = try await QuotaMockSocket.fetch(timeout: 0.25) { peer in
            try peer.handshake()
            try peer.expectQuotaRequest()
            XCTAssertTrue(try peer.sawEOF())
        }
        XCTAssertNil(result)
        let elapsed = startedAt.duration(to: .now)
        XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(200))
        XCTAssertLessThan(elapsed, .seconds(2))
    }

    func testReturnsNilOnCloseFrame() async throws {
        let result = try await QuotaMockSocket.fetch { peer in
            try peer.handshake()
            try peer.expectQuotaRequest()
            let reason = Data([0x03, 0xE8])
            try peer.write(peer.frame(reason, opcode: 0x8))
            let reply = try peer.readClientFrame()
            XCTAssertEqual(reply.opcode, 0x8)
            XCTAssertEqual(reply.payload, reason)
        }
        XCTAssertNil(result)
    }

    private nonisolated static let primaryResponse = """
    {"jsonrpc":"2.0","id":2,"result":{"accountId":"account-test","rateLimits":{
      "primary":{"usedPercent":60,"windowDurationMins":10080,"resetsAt":1800000000},
      "secondary":{"usedPercent":15.5,"windowDurationMins":300,"resetsAt":1800001000}
    }}}
    """

    private func fetchResponse(_ response: String) async throws -> CodexLiveRateLimitsResult? {
        try await QuotaMockSocket.fetch { peer in
            try peer.handshake()
            try peer.expectQuotaRequest()
            try peer.write(peer.frame(Data(response.utf8)))
        }
    }
}

private struct QuotaMockSocket {
    enum MockError: Error {
        case socketFailure
    }

    let descriptor: Int32

    static func makeURL() -> URL {
        URL(fileURLWithPath: "/tmp/ap-ws-\(UUID().uuidString.prefix(8)).sock")
    }

    static func fetch(
        timeout: TimeInterval = 2.5,
        handle: @escaping @Sendable (QuotaMockSocket) throws -> Void
    ) async throws -> CodexLiveRateLimitsResult? {
        let url = makeURL()
        let listener = try await onQueue { try listen(at: url) }
        async let server: Void = onQueue {
            defer {
                close(listener)
                unlink(url.path)
            }
            var event = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&event, 1, 3_000) == 1 else { throw MockError.socketFailure }
            let peer = accept(listener, nil, nil)
            guard peer >= 0 else { throw MockError.socketFailure }
            defer { close(peer) }
            try configure(peer)
            try handle(QuotaMockSocket(descriptor: peer))
        }
        let result = await CodexAppServerQuotaClient(socketURL: url).fetchRateLimits(timeoutSec: timeout)
        try await server
        return result
    }

    private static func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    private static func listen(at url: URL) throws -> Int32 {
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { throw MockError.socketFailure }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: url.path.utf8) }
        let size = socklen_t(address.sun_len)
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, size) }
        }
        guard status == 0 else {
            close(listener)
            throw MockError.socketFailure
        }
        guard Darwin.listen(listener, 1) == 0 else {
            close(listener)
            unlink(url.path)
            throw MockError.socketFailure
        }
        return listener
    }

    private static func configure(_ peer: Int32) throws {
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        var enabled: Int32 = 1
        let size = socklen_t(MemoryLayout<timeval>.size)
        guard setsockopt(peer, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0,
              setsockopt(peer, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0,
              setsockopt(peer, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw MockError.socketFailure
        }
    }

    func readUpgradeRequest() throws -> String {
        var request = Data()
        while !request.suffix(4).elementsEqual([13, 10, 13, 10]) {
            guard request.count < 4_096 else { throw MockError.socketFailure }
            request.append(try read(1))
        }
        return try XCTUnwrap(String(data: request, encoding: .utf8))
    }

    func handshake(coalescedPing: Data? = nil) throws {
        let request = try readUpgradeRequest()
        let lines = request.components(separatedBy: "\r\n")
        XCTAssertEqual(lines.first, "GET /rpc HTTP/1.1")
        XCTAssertTrue(lines.contains("Host: localhost"))
        XCTAssertTrue(lines.contains("Upgrade: websocket"))
        XCTAssertTrue(lines.contains("Connection: Upgrade"))
        XCTAssertTrue(lines.contains("Sec-WebSocket-Version: 13"))
        let keyLine = try XCTUnwrap(lines.first { $0.hasPrefix("Sec-WebSocket-Key: ") })
        let key = String(keyLine.dropFirst("Sec-WebSocket-Key: ".count))
        XCTAssertEqual(Data(base64Encoded: key)?.count, 16)
        let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
        let acceptKey = Data(digest).base64EncodedString()
        let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Accept: \(acceptKey)\r\n\r\n"
        let firstFrame = coalescedPing.map { frame($0, opcode: 0x9) } ?? Data()
        try write(Data(response.utf8) + firstFrame)

        let initialize = try rpc(method: "initialize", id: 1)
        let params = initialize["params"] as? [String: Any]
        XCTAssertEqual(
            params?["clientInfo"] as? [String: String],
            ["name": "agypulse", "title": "AgyPulse", "version": "1.0.0"]
        )
        XCTAssertEqual((params?["capabilities"] as? [String: Bool])?["experimentalApi"], true)
        if let coalescedPing { try expectPong(coalescedPing) }
        try write(frame(Data(#"{"jsonrpc":"2.0","id":1,"result":{}}"#.utf8)))
    }

    func expectQuotaRequest() throws {
        let initialized = try rpc(method: "initialized", id: nil)
        XCTAssertEqual((initialized["params"] as? [String: String])?.isEmpty, true)
        let quota = try rpc(method: "account/rateLimits/read", id: 2)
        XCTAssertEqual((quota["params"] as? [String: String])?.isEmpty, true)
    }

    func expectPong(_ payload: Data) throws {
        let pong = try readClientFrame()
        XCTAssertEqual(pong.opcode, 0xA)
        XCTAssertEqual(pong.payload, payload)
    }

    private func rpc(method: String, id: Int?) throws -> [String: Any] {
        let request = try readClientFrame()
        XCTAssertEqual(request.opcode, 0x1)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.payload) as? [String: Any])
        XCTAssertEqual(body["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(body["method"] as? String, method)
        XCTAssertEqual(body["id"] as? Int, id)
        if id == nil { XCTAssertNil(body["id"]) }
        return body
    }

    func frame(_ payload: Data, opcode: UInt8 = 0x1, final: Bool = true) -> Data {
        var bytes = Data([(final ? 0x80 : 0x00) | opcode])
        switch payload.count {
        case 0...125:
            bytes.append(UInt8(payload.count))
        case 126...65_535:
            bytes.append(126)
            withUnsafeBytes(of: UInt16(payload.count).bigEndian) { bytes.append(contentsOf: $0) }
        default:
            bytes.append(127)
            withUnsafeBytes(of: UInt64(payload.count).bigEndian) { bytes.append(contentsOf: $0) }
        }
        bytes.append(payload)
        return bytes
    }

    func readClientFrame() throws -> (opcode: UInt8, payload: Data) {
        let header = [UInt8](try read(2))
        guard header[0] & 0x80 != 0, header[1] & 0x80 != 0 else {
            XCTFail("客户端帧必须带掩码并设置 FIN")
            throw MockError.socketFailure
        }
        let code = Int(header[1] & 0x7F)
        let count = code == 126 ? try read(2).reduce(0) { ($0 << 8) | Int($1) } : code
        guard code != 127 else { throw MockError.socketFailure }
        let mask = [UInt8](try read(4))
        let masked = try read(count)
        let payload = Data(masked.enumerated().map { $0.element ^ mask[$0.offset % 4] })
        return (header[0] & 0x0F, payload)
    }

    func sawEOF() throws -> Bool {
        var byte: UInt8 = 0
        let count = recv(descriptor, &byte, 1, 0)
        guard count >= 0 else { throw MockError.socketFailure }
        return count == 0
    }

    private func read(_ count: Int) throws -> Data {
        var bytes = Data(count: count)
        try bytes.withUnsafeMutableBytes { buffer in
            var offset = 0
            while offset < count {
                let received = recv(descriptor, buffer.baseAddress?.advanced(by: offset), count - offset, 0)
                guard received > 0 else { throw MockError.socketFailure }
                offset += received
            }
        }
        return bytes
    }

    func write(_ bytes: Data) throws {
        try bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let sent = send(descriptor, buffer.baseAddress?.advanced(by: offset), buffer.count - offset, 0)
                guard sent > 0 else { throw MockError.socketFailure }
                offset += sent
            }
        }
    }
}
