import Foundation
import os
import XCTest
@testable import AgyPulseCore

private class LocalOpenAIMockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (Int, Data)
    private static let handlerLock = OSAllocatedUnfairLock<Handler?>(initialState: nil)

    static func installHandler(_ handler: Handler?) {
        handlerLock.withLock { $0 = handler }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handlerLock.withLock({ $0 }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (statusCode, body) = try handler(request)
            let url = request.url ?? URL(string: "http://127.0.0.1")!
            let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

/// 本地 OpenAI 兼容模型服务（Ollama / LM Studio / MLX）免 Key 判定、探测与思考块清洗测试
final class SessionRecapLocalOpenAITests: XCTestCase {
    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LocalOpenAIMockURLProtocol.self]
        return URLSession(configuration: config)
    }

    func testIsLocalOrPrivateNetworkEndpointClassification() {
        let cgnatStart = ["100", "64", "0", "1"].joined(separator: ".")
        let cgnatEnd = ["100", "127", "255", "1"].joined(separator: ".")
        let localURLs = [
            "http://127.0.0.1:11434/v1",
            "http://localhost:1234/v1",
            "http://[::1]:8080/v1",
            "http://mac-mini.local:11434/v1",
            "http://10.0.1.2:11434/v1",
            "http://172.16.0.1:11434/v1",
            "http://172.31.255.254:11434/v1",
            "http://192.168.1.100:11434/v1",
            "http://\(cgnatStart):11434/v1",
            "http://\(cgnatEnd):11434/v1",
        ]
        for raw in localURLs {
            let url = URL(string: raw)!
            XCTAssertTrue(SessionRecapGenerator.isLocalOrPrivateNetworkEndpoint(url), "应识别为本地/私网地址：\(raw)")
        }

        let publicURLs = [
            "https://api.openai.com/v1",
            "https://api.example.com/v1",
            "http://172.15.0.1/v1",
            "http://172.32.0.1/v1",
            "http://100.63.0.1/v1",
            "http://100.128.0.1/v1",
            "http://8.8.8.8/v1",
        ]
        for raw in publicURLs {
            let url = URL(string: raw)!
            XCTAssertFalse(SessionRecapGenerator.isLocalOrPrivateNetworkEndpoint(url), "不应误判为本地地址：\(raw)")
        }
    }

    func testCallOpenAICompatibleAllowsBlankKeyForLocalAndRequiresKeyForPublic() async throws {
        let authHeaderBox = OSAllocatedUnfairLock<[String?]>(initialState: [])
        let session = makeMockSession()
        defer { LocalOpenAIMockURLProtocol.installHandler(nil) }

        LocalOpenAIMockURLProtocol.installHandler { request in
            authHeaderBox.withLock { $0.append(request.value(forHTTPHeaderField: "Authorization")) }
            let json = #"{"choices":[{"message":{"content":"<think>推理中</think>已完成本地摘要，下一步可验证 UI。"}}]}"#
            return (200, Data(json.utf8))
        }

        // 本机环回与局域网/CGNAT 私网地址留空 API Key 应直连成功，且不发送 Authorization 头
        let lanHost = ["192", "168", "1", "88"].joined(separator: ".")
        for baseURL in ["http://127.0.0.1:11434", "http://\(lanHost):11434/v1"] {
            let prefs = SessionRecapPreferences(engineMode: .openAICompatible, openAIBaseURL: baseURL, openAIModel: "gemma3:4b")
            let result = try await SessionRecapGenerator.callOpenAICompatible(
                prompt: "总结", preferences: prefs, apiKey: "   ", urlSession: session
            )
            XCTAssertEqual(result, "已完成本地摘要，下一步可验证 UI。")
        }
        XCTAssertEqual(authHeaderBox.withLock { $0 }, [nil, nil])

        // 公网域名留空 API Key 必须拒绝并抛出 missingAPIKey
        let publicPrefs = SessionRecapPreferences(
            engineMode: .openAICompatible,
            openAIBaseURL: "https://api.example.com/v1"
        )
        do {
            _ = try await SessionRecapGenerator.callOpenAICompatible(
                prompt: "总结", preferences: publicPrefs, apiKey: "", urlSession: session
            )
            XCTFail("公网接口未填 Key 时应拒绝调用")
        } catch let error as SessionRecapError {
            XCTAssertEqual(error, .missingAPIKey)
        }

        // 公网填写 Key 后应正确附带 Bearer 头
        let authed = try await SessionRecapGenerator.callOpenAICompatible(
            prompt: "总结", preferences: publicPrefs, apiKey: "sk-secret", urlSession: session
        )
        XCTAssertEqual(authed, "已完成本地摘要，下一步可验证 UI。")
        XCTAssertEqual(authHeaderBox.withLock { $0 }.last ?? nil, "Bearer sk-secret")
    }

    func testSanitizeRecapOutputStripsThinkBlocks() {
        let multilineThink = """
        <think>
        1. 用户刚修完弹窗定位。
        2. 下一步要跑测试。
        </think>
        总结：已修复弹窗定位并同步双机，下一步运行全量单测。
        """
        XCTAssertEqual(
            SessionRecapGenerator.sanitizeRecapOutput(multilineThink),
            "已修复弹窗定位并同步双机，下一步运行全量单测。"
        )

        let upperThink = "<THINK>internal reasoning</THINK>**回顾：** 正在等待用户确认部署。"
        XCTAssertEqual(SessionRecapGenerator.sanitizeRecapOutput(upperThink), "正在等待用户确认部署。")

        let unclosedWithPrefix = "已完成本地模型配置，可直接在设置页测试。<think>多余半截草稿"
        XCTAssertEqual(SessionRecapGenerator.sanitizeRecapOutput(unclosedWithPrefix), "已完成本地模型配置，可直接在设置页测试。")
    }

    func testProbeLocalOpenAIServiceReturnsFirstReachablePreset() async {
        let session = makeMockSession()
        defer { LocalOpenAIMockURLProtocol.installHandler(nil) }

        LocalOpenAIMockURLProtocol.installHandler { request in
            let port = request.url?.port
            if port == 11434 {
                throw URLError(.cannotConnectToHost)
            }
            if port == 1234 {
                let json = #"{"data":[{"id":"gemma3:4b"},{"id":"qwen2.5:3b"}]}"#
                return (200, Data(json.utf8))
            }
            return (404, Data())
        }

        let probed = await SessionRecapModelDiscovery.probeLocalOpenAIService(urlSession: session, timeoutSec: 1.0)
        XCTAssertEqual(probed?.preset.id, "lmstudio")
        XCTAssertEqual(probed?.models.map(\.id), ["gemma3:4b", "qwen2.5:3b"])
    }
}
