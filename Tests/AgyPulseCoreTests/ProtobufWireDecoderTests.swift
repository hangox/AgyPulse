import XCTest
@testable import AgyPulseCore

/// Protobuf Wire 编码测试构造辅助器（供单元测试生成合成二进制载荷）
enum TestProtoEncoder {
    static func varint(_ value: UInt64) -> Data {
        var out = Data()
        var rem = value
        while rem >= 0x80 {
            out.append(UInt8((rem & 0x7F) | 0x80))
            rem >>= 7
        }
        out.append(UInt8(rem))
        return out
    }

    static func zigZag(_ signed: Int64) -> UInt64 {
        let bitPattern = UInt64(bitPattern: signed)
        let signMask = UInt64(bitPattern: signed >> 63)
        return (bitPattern << 1) ^ signMask
    }

    static func tag(field: Int, wireType: Int) -> Data {
        varint(UInt64((field << 3) | wireType))
    }

    static func varintField(_ field: Int, _ value: UInt64) -> Data {
        tag(field: field, wireType: 0) + varint(value)
    }

    static func dataField(_ field: Int, _ payload: Data) -> Data {
        tag(field: field, wireType: 2) + varint(UInt64(payload.count)) + payload
    }

    static func stringField(_ field: Int, _ text: String) -> Data {
        dataField(field, Data(text.utf8))
    }

    static func timestampField(_ field: Int, seconds: Int64, nanos: Int64 = 0) -> Data {
        var body = varintField(1, UInt64(bitPattern: seconds))
        if nanos != 0 {
            body += varintField(2, UInt64(bitPattern: nanos))
        }
        return dataField(field, body)
    }
}

/// ProtobufWireDecoder、ModelCatalog 与 ToolActionFormatter 全量单元测试
final class ProtobufWireDecoderTests: XCTestCase {
    func testVarintZigZagFixedAndNestedDecoding() {
        var payload = Data()
        payload += TestProtoEncoder.varintField(1, 150)
        payload += TestProtoEncoder.varintField(2, TestProtoEncoder.zigZag(-42))
        payload += TestProtoEncoder.tag(field: 3, wireType: 1) + Data([1, 2, 3, 4, 5, 6, 7, 8])
        payload += TestProtoEncoder.tag(field: 4, wireType: 5) + Data([9, 10, 11, 12])
        payload += TestProtoEncoder.stringField(5, "你好 AgyPulse")
        payload += TestProtoEncoder.stringField(5, "第二条")
        payload += TestProtoEncoder.timestampField(6, seconds: 1_795_074_127, nanos: 786_000_000)

        let msg = ProtobufWireDecoder.decode(payload)
        XCTAssertEqual(msg.getVarint(1), 150)
        XCTAssertEqual(msg.getZigZagInt64(2), -42)
        XCTAssertEqual(msg.getString(5), "你好 AgyPulse")
        XCTAssertEqual(msg.getDataList(5).count, 2)

        let ts = ProtobufWireDecoder.parseTimestamp(from: msg.getData(6))
        XCTAssertEqual(ts, 1_795_074_127.786, accuracy: 0.000_001)
    }

    func testTruncatedAndMalformedBuffersNeverCrash() {
        XCTAssertTrue(ProtobufWireDecoder.decode(Data()).fields.isEmpty)

        // 长度声明 50 字节但实际只有 3 字节的截断包
        let truncated = TestProtoEncoder.varintField(1, 7)
            + TestProtoEncoder.tag(field: 2, wireType: 2)
            + TestProtoEncoder.varint(50)
            + Data([0x41, 0x42, 0x43])
        let msg1 = ProtobufWireDecoder.decode(truncated)
        XCTAssertEqual(msg1.getVarint(1), 7)
        XCTAssertNil(msg1.getData(2))

        // 超过 10 字节的损坏 Varint（防止 64 位移位溢出崩溃）
        let badVarint = Data(repeating: 0x81, count: 14)
        let msg2 = ProtobufWireDecoder.decode(badVarint)
        XCTAssertTrue(msg2.fields.isEmpty)

        // 未知 WireType = 6
        let unknownWire = TestProtoEncoder.varintField(1, 99)
            + TestProtoEncoder.tag(field: 2, wireType: 6)
        let msg3 = ProtobufWireDecoder.decode(unknownWire)
        XCTAssertEqual(msg3.getVarint(1), 99)
    }

    func testModelCatalogPlaceholderAndDynamicMerge() {
        let catalog = ModelCatalog(initialLabels: [
            1437: "Gemini 2.5 Pro (Med)",
            1669: "Gemini 2.5 Flash (Orchestrator)",
        ])
        XCTAssertEqual(catalog.label(for: 1437), "Gemini 2.5 Pro (Med)")
        XCTAssertEqual(catalog.label(for: 1669), "Gemini 2.5 Flash (Orchestrator)")
        XCTAssertTrue(catalog.hasKnownLabel(for: 1669))
        XCTAssertFalse(catalog.hasKnownLabel(for: 9999))
        XCTAssertEqual(catalog.label(for: 9999), "Model #9999")
        XCTAssertEqual(ModelCatalog.parsePlaceholderModelId("MODEL_PLACEHOLDER_M667"), 1667)
        XCTAssertNil(ModelCatalog.parsePlaceholderModelId("INVALID_ENUM"))

        let sampleStatusJSON = """
        {
          "userStatus": {
            "cascadeModelConfigData": {
              "clientModelConfigs": [
                {
                  "label": "Gemini 2.5 Pro (Medium)",
                  "modelOrAlias": { "model": "MODEL_PLACEHOLDER_M777" }
                }
              ]
            }
          }
        }
        """
        let merged = catalog.mergeUserStatusJSON(Data(sampleStatusJSON.utf8))
        XCTAssertEqual(merged, 1)
        XCTAssertEqual(catalog.label(for: 1777), "Gemini 2.5 Pro (Med)")
    }

    func testToolActionCopyPayloadAndTruncationLimit() {
        let longCmd = String(repeating: "echo hello_world; ", count: 200)
        XCTAssertGreaterThan(longCmd.count, ToolAction.maxCopyPayloadLength)

        let rawCmdJSON = #"{"toolSummary":"执行长构建","CommandLine":""# + longCmd + #"}"#
        // 构造合法 JSON 验证 2048 截断
        let validCmdDict: [String: Any] = ["toolSummary": "执行长构建", "CommandLine": longCmd]
        let cmdData = (try? JSONSerialization.data(withJSONObject: validCmdDict)) ?? Data()
        let cmdStr = String(data: cmdData, encoding: .utf8) ?? rawCmdJSON

        let cmdAction = ToolActionFormatter.formatToolAction(toolName: "run_command", rawArgs: cmdStr)
        XCTAssertEqual(cmdAction.kind, .cmd)
        XCTAssertEqual(cmdAction.badge, "终端")
        XCTAssertEqual(cmdAction.text, "执行长构建")
        XCTAssertEqual(cmdAction.copyPayload?.count, ToolAction.maxCopyPayloadLength)

        let readAction = ToolActionFormatter.formatToolAction(
            toolName: "read_file",
            rawArgs: #"{"Path":"/Users/dev/Projects/AgyPulse/Package.swift","StartLine":1,"EndLine":42}"#
        )
        XCTAssertEqual(readAction.kind, .read)
        XCTAssertEqual(readAction.text, "Package.swift (L1-42)")
        XCTAssertEqual(readAction.copyPayload, "/Users/dev/Projects/AgyPulse/Package.swift")

        let writeAction = ToolActionFormatter.formatToolAction(
            toolName: "write_file",
            rawArgs: #"{"Path":"/tmp/demo.swift"}"#
        )
        XCTAssertEqual(writeAction.kind, .write)
        XCTAssertEqual(writeAction.copyPayload, "/tmp/demo.swift")
    }

    func testExtractStepActionsMergingAndFallbacks() {
        let toolBlock1 = TestProtoEncoder.stringField(2, "edit_file")
            + TestProtoEncoder.stringField(3, #"{"Path":"/a/Foo.swift"}"#)
        let toolBlock2 = TestProtoEncoder.stringField(2, "edit_file")
            + TestProtoEncoder.stringField(3, #"{"Path":"/b/Foo.swift"}"#)

        let planner = TestProtoEncoder.stringField(1, "已完成 **Foo.swift** 修改")
            + TestProtoEncoder.stringField(3, "先分析结构再修改")
            + TestProtoEncoder.dataField(7, toolBlock1)
            + TestProtoEncoder.dataField(7, toolBlock2)
        let root = TestProtoEncoder.dataField(20, planner)

        let extracted = ToolActionFormatter.extractStepActions(from: root)
        XCTAssertEqual(extracted.actions.count, 2)
        XCTAssertEqual(extracted.actions[0].kind, .edit)
        XCTAssertEqual(extracted.actions[0].text, "Foo.swift")
        XCTAssertEqual(extracted.actions[0].count, 2)
        XCTAssertEqual(extracted.actions[0].copyPayload, "/a/Foo.swift")
        XCTAssertEqual(extracted.actions[1].kind, .reply)
        XCTAssertEqual(extracted.thinkingPreview, "先分析结构再修改")
    }

    func testFormatFocusStepsAndLongToolBadgeTruncation() {
        let focusAction = ToolActionFormatter.formatToolAction(
            toolName: "update_focus",
            rawArgs: #"{"focus":"兼容 2.34 daemon 发现"}"#
        )
        XCTAssertEqual(focusAction.kind, .think)
        XCTAssertEqual(focusAction.badge, "状态")
        XCTAssertEqual(focusAction.text, "兼容 2.34 daemon 发现")

        let stepsAction = ToolActionFormatter.formatToolAction(
            toolName: "update_steps",
            rawArgs: #"{"steps":[{"status":"done","title":"调研完成"},{"status":"in_progress","title":"修复时间轴折行"}]}"#
        )
        XCTAssertEqual(stepsAction.kind, .think)
        XCTAssertEqual(stepsAction.badge, "清单")
        XCTAssertEqual(stepsAction.text, "修复时间轴折行")

        let longBadgeAction = ToolActionFormatter.formatToolAction(
            toolName: "very_long_custom_mcp_tool_name",
            rawArgs: #"{"param":1}"#
        )
        XCTAssertLessThanOrEqual(longBadgeAction.badge.utf16.count, 17)
        XCTAssertTrue(longBadgeAction.badge.hasSuffix("…"))
    }
}

extension ProtobufWireDecoderTests {
    func testToolPreviewStopsAtUTF16BoundaryAndPreservesCopyPayload() {
        let longText = "  #标题  🐾\n" + String(repeating: "长正文", count: 10_000)
        XCTAssertEqual(ToolActionFormatter.cleanOneLine(longText, maxLen: 5), "标题 🐾…")
        XCTAssertEqual(ToolActionFormatter.cleanOneLine("a🐾b", maxLen: 2), "a…")
        XCTAssertEqual(ToolActionFormatter.cleanOneLine("a👨‍👩‍👧b", maxLen: 4), "a…")
        XCTAssertEqual(ToolActionFormatter.collapseSingleLine("  #标题  🐾  ", maxLen: 6), "#标题 🐾")
        XCTAssertEqual(ToolActionFormatter.cleanOneLine("  ## a   _  ", maxLen: 1), "a")
        let command = String(repeating: "echo test ", count: 90) + "done"
        let action = ToolActionFormatter.formatToolAction(toolName: "run_command", rawArgs: "{\"CommandLine\":\"\(command)\"}")
        XCTAssertEqual(action.copyPayload, command)
        XCTAssertLessThanOrEqual(action.detail.utf16.count, 161)
    }
}
