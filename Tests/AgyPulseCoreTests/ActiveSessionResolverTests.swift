import Foundation
import XCTest
@testable import AgyPulseCore

/// ActiveSessionResolver 对 pbtxt 词法转义、多行格式、窗口标题匹配与查看时间排序的单元测试
final class ActiveSessionResolverTests: XCTestCase {
    private var tempDirURL: URL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDirURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-session-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: tempDirURL.appendingPathComponent("annotations"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: tempDirURL.appendingPathComponent("conversations"),
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDirURL)
        try super.tearDownWithError()
    }

    func testParseSingleLineAndEscapedMultilinePbtxt() {
        let realSample = #"title:"antigravity辅助工具推荐" archived:true "#
            + #"archival_status_timestamp:{seconds:1794881297 nanos:530924000} "#
            + #"last_user_view_time:{seconds:1795074127 nanos:786000000}"#
        let rec1 = ActiveSessionResolver.parseAnnotationPbtxt(realSample, conversationId: "conv-1")
        XCTAssertEqual(rec1.title, "antigravity辅助工具推荐")
        XCTAssertTrue(rec1.isArchived)
        XCTAssertFalse(rec1.isPlanExecute)
        XCTAssertEqual(rec1.lastUserViewTimeSec, 1_795_074_127.786, accuracy: 0.000_001)

        // 多行格式 + 转义双引号 + 反斜杠 + 相邻字符串拼接 + 八进制 UTF-8 ("中" = \344\270\255)
        let multilineSample = """
        title: "重构 \\"AgyPulse\\" 核心\\n"
               "模块 \\344\\270\\255"
        last_user_view_time: {
          seconds: 1795080000
          nanos: 125000000
        }
        plan_execute: true
        """
        let rec2 = ActiveSessionResolver.parseAnnotationPbtxt(multilineSample, conversationId: "conv-2")
        XCTAssertEqual(rec2.title, "重构 \"AgyPulse\" 核心\n模块 中")
        XCTAssertFalse(rec2.isArchived)
        XCTAssertTrue(rec2.isPlanExecute)
        XCTAssertEqual(rec2.lastUserViewTimeSec, 1_795_080_000.125, accuracy: 0.000_001)

        let compactLine = #"title:"排查" plan_execute:true"#
        XCTAssertTrue(ActiveSessionResolver.parseAnnotationPbtxt(compactLine, conversationId: "conv-3").isPlanExecute)
        let explicitFalse = #"title:"普通" plan_execute: false"#
        XCTAssertFalse(ActiveSessionResolver.parseAnnotationPbtxt(explicitFalse, conversationId: "conv-4").isPlanExecute)
    }

    func testAnnotationPlanExecutePropagationAndDirectLookup() throws {
        try writeDummyDB(id: "conv-pe", mtime: 1_795_099_000)
        try writeDummyDB(id: "conv-plain", mtime: 1_795_090_000)
        try #"title:"编排任务" last_user_view_time:{seconds:1795099000 nanos:0} plan_execute:true"#.write(
            to: tempDirURL.appendingPathComponent("annotations/conv-pe.pbtxt"),
            atomically: true,
            encoding: .utf8
        )
        try #"title:"普通任务" last_user_view_time:{seconds:1795090000 nanos:0}"#.write(
            to: tempDirURL.appendingPathComponent("annotations/conv-plain.pbtxt"),
            atomically: true,
            encoding: .utf8
        )

        let resolver = ActiveSessionResolver(antigravityDir: tempDirURL)
        let resolved = resolver.resolveActiveConversation(windowTitle: "编排任务 — Antigravity")
        XCTAssertEqual(resolved?.conversationId, "conv-pe")
        XCTAssertEqual(resolved?.isPlanExecute, true)
        XCTAssertTrue(resolver.isPlanExecute(for: "conv-pe"))
        XCTAssertFalse(resolver.isPlanExecute(for: "conv-plain"))
        XCTAssertFalse(resolver.isPlanExecute(for: "conv-missing"))
    }

    func testParsePreselectedModelFromStatePbtxt() {
        let stateContent = """
        agent_onboarding_completed: AGENT_ONBOARDING_STATE_COMPLETED
        last_selected_agent_model: MODEL_PLACEHOLDER_M537
        product_skin: PRODUCT_SKIN_DEVELOPER
        """
        XCTAssertEqual(
            ActiveSessionResolver.parsePreselectedModelId(fromStatePbtxt: stateContent),
            1537
        )
    }

    func testResolveActiveConversationWindowTitleAndViewTimePriority() throws {
        let stateFile = tempDirURL.appendingPathComponent("antigravity_state.pbtxt")
        try "last_selected_agent_model: MODEL_PLACEHOLDER_M667\n".write(
            to: stateFile,
            atomically: true,
            encoding: .utf8
        )

        // 创建两个真实会话文件与对应 annotation
        try writeDummyDB(id: "conv-older-viewed", mtime: 1_795_090_000)
        try writeDummyDB(id: "conv-newer-viewed", mtime: 1_795_010_000)

        try #"title:"后端接口重构" last_user_view_time:{seconds:1795050000 nanos:0}"#.write(
            to: tempDirURL.appendingPathComponent("annotations/conv-older-viewed.pbtxt"),
            atomically: true,
            encoding: .utf8
        )
        try #"title:"AgyPulse 浮窗动效" last_user_view_time:{seconds:1795095000 nanos:500000000}"#.write(
            to: tempDirURL.appendingPathComponent("annotations/conv-newer-viewed.pbtxt"),
            atomically: true,
            encoding: .utf8
        )

        let resolver = ActiveSessionResolver(antigravityDir: tempDirURL)

        // 1. 无窗口标题时，优先选择 last_user_view_time 最新的会话（即使另一个 db mtime 较新）
        let autoResolved = resolver.resolveActiveConversation(windowTitle: nil)
        XCTAssertEqual(autoResolved?.conversationId, "conv-newer-viewed")
        XCTAssertEqual(autoResolved?.matchedByWindowTitle, false)
        XCTAssertEqual(autoResolved?.preselectedModelId, 1667)

        // 2. 传入焦点窗口标题时，精准命中对应窗口正在展示的会话
        let titleResolved = resolver.resolveActiveConversation(
            windowTitle: "后端接口重构 — Antigravity"
        )
        XCTAssertEqual(titleResolved?.conversationId, "conv-older-viewed")
        XCTAssertEqual(titleResolved?.matchedByWindowTitle, true)
    }

    func testFallbackToWalMtimeWhenNoAnnotationsExist() throws {
        try writeDummyDB(id: "conv-wal-old", mtime: 1_795_001_000)
        try writeDummyDB(id: "conv-wal-hot", mtime: 1_795_001_000)
        let walURL = tempDirURL
            .appendingPathComponent("conversations")
            .appendingPathComponent("conv-wal-hot.db-wal")
        try Data("wal".utf8).write(to: walURL)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_795_099_999)],
            ofItemAtPath: walURL.path
        )

        let resolver = ActiveSessionResolver(antigravityDir: tempDirURL)
        let resolved = resolver.resolveActiveConversation()
        XCTAssertEqual(resolved?.conversationId, "conv-wal-hot")
    }

    func testParseHostRouteSignalAndThreeSegmentTitleAndDirectLock() async throws {
        XCTAssertEqual(
            ActiveSessionResolver.parseHostRouteSignal(
                fromAXURL: "http://127.0.0.1:51605/c/51d279c0-681b-409c-9d88-404870e14e37?project=abc"
            ),
            .conversation(id: "51d279c0-681b-409c-9d88-404870e14e37")
        )
        XCTAssertEqual(
            ActiveSessionResolver.parseHostRouteSignal(fromAXURL: "http://localhost:51605/?project=abc"),
            .blankNewConversation
        )
        XCTAssertNil(
            ActiveSessionResolver.parseHostRouteSignal(fromAXURL: "https://example.com/c/51d279c0")
        )

        try writeDummyDB(id: "conv-target", mtime: 1_795_001_000)
        try writeDummyDB(id: "conv-bg-hot", mtime: 1_795_099_999)
        try #"title:"目标会话" last_user_view_time:{seconds:1795001000 nanos:0}"#.write(
            to: tempDirURL.appendingPathComponent("annotations/conv-target.pbtxt"),
            atomically: true,
            encoding: .utf8
        )
        try #"title:"AgyPulse" last_user_view_time:{seconds:1795099999 nanos:0}"#.write(
            to: tempDirURL.appendingPathComponent("annotations/conv-bg-hot.pbtxt"),
            atomically: true,
            encoding: .utf8
        )
        try "last_selected_agent_model: MODEL_PLACEHOLDER_M535\n".write(
            to: tempDirURL.appendingPathComponent("antigravity_state.pbtxt"),
            atomically: true,
            encoding: .utf8
        )

        let resolver = ActiveSessionResolver(antigravityDir: tempDirURL)
        let titleMatch = resolver.resolveActiveConversation(windowTitle: "目标会话 - AgyPulse - Antigravity")
        XCTAssertEqual(titleMatch?.conversationId, "conv-target")

        let directLock = resolver.resolveActiveConversation(
            windowTitle: nil,
            routeSignal: .conversation(id: "conv-target")
        )
        XCTAssertEqual(directLock?.conversationId, "conv-target")
        XCTAssertEqual(directLock?.matchedByWindowTitle, true)

        let service = TelemetryService(antigravityDir: tempDirURL)
        let blankSnapshot = await service.fetchSnapshot(
            conversationId: "auto",
            routeSignal: .blankNewConversation
        )
        XCTAssertEqual(blankSnapshot.conversationId, "")
        XCTAssertEqual(blankSnapshot.conversationTitle, "新会话")
        XCTAssertEqual(blankSnapshot.stats.liveActivity.title, "新会话 · 等待输入")
        XCTAssertEqual(blankSnapshot.preselectedModelId, 1535)
    }

    func testHostRouteSignalStabilizerGraceWindowAndReset() {
        var stabilizer = HostRouteSignalStabilizer()
        XCTAssertEqual(stabilizer.graceWindowNs, 450_000_000)

        // 尚未出现过有效路由时遇到 nil，直接返回 nil 且不触发重探
        let initialNil = stabilizer.stabilize(probed: nil, nowNs: 100_000_000)
        XCTAssertNil(initialNil.effectiveSignal)
        XCTAssertFalse(initialNil.shouldScheduleRecheck)

        // 命中有效路由时立即更新且清除空窗标记
        let firstRoute = HostRouteSignal.conversation(id: "conv-a")
        let hitFirst = stabilizer.stabilize(probed: firstRoute, nowNs: 1_000_000_000)
        XCTAssertEqual(hitFirst.effectiveSignal, firstRoute)
        XCTAssertFalse(hitFirst.shouldScheduleRecheck)

        // 瞬态空窗起算点及 450ms 保护窗内均保留上次有效路由，并请求 140ms 重探
        let nilStart = stabilizer.stabilize(probed: nil, nowNs: 2_000_000_000)
        XCTAssertEqual(nilStart.effectiveSignal, firstRoute)
        XCTAssertTrue(nilStart.shouldScheduleRecheck)

        let within140ms = stabilizer.stabilize(probed: nil, nowNs: 2_140_000_000)
        XCTAssertEqual(within140ms.effectiveSignal, firstRoute)
        XCTAssertTrue(within140ms.shouldScheduleRecheck)

        let atGraceEdge = stabilizer.stabilize(probed: nil, nowNs: 2_450_000_000)
        XCTAssertEqual(atGraceEdge.effectiveSignal, firstRoute)
        XCTAssertTrue(atGraceEdge.shouldScheduleRecheck)

        // 超过 450ms 后清空缓存并返回 nil，停止重探
        let expired = stabilizer.stabilize(probed: nil, nowNs: 2_450_000_001)
        XCTAssertNil(expired.effectiveSignal)
        XCTAssertFalse(expired.shouldScheduleRecheck)
        XCTAssertNil(stabilizer.lastValidSignal)

        // 保护窗内若恢复新路由（包括空白新会话页），立即切换并清空空窗计时；reset 后彻底清空
        _ = stabilizer.stabilize(probed: firstRoute, nowNs: 3_000_000_000)
        _ = stabilizer.stabilize(probed: nil, nowNs: 3_100_000_000)
        let recovered = stabilizer.stabilize(probed: .blankNewConversation, nowNs: 3_200_000_000)
        XCTAssertEqual(recovered.effectiveSignal, .blankNewConversation)
        XCTAssertFalse(recovered.shouldScheduleRecheck)

        stabilizer.reset()
        XCTAssertNil(stabilizer.lastValidSignal)
        let afterReset = stabilizer.stabilize(probed: nil, nowNs: 3_250_000_000)
        XCTAssertNil(afterReset.effectiveSignal)
        XCTAssertFalse(afterReset.shouldScheduleRecheck)
    }

    func testFastSingleConversationResolutionAndBlankRoute() throws {
        let annURL = tempDirURL.appendingPathComponent("annotations/conv-fast-1.pbtxt")
        let pbtxt = #"title: "直锁快路径验证" last_user_view_time: { seconds: 1795100000 nanos: 500000000 } plan_execute: true"#
        try pbtxt.write(to: annURL, atomically: true, encoding: .utf8)
        let stateURL = tempDirURL.appendingPathComponent("antigravity_state.pbtxt")
        try #"last_selected_agent_model: "MODEL_PLACEHOLDER_M535""#.write(to: stateURL, atomically: true, encoding: .utf8)
        try writeDummyDB(id: "conv-fast-1", mtime: 1_795_100_120)

        let resolver = ActiveSessionResolver(antigravityDir: tempDirURL)
        XCTAssertNil(resolver.resolveActiveConversation(windowTitle: "任意窗口", routeSignal: .blankNewConversation))
        XCTAssertTrue(resolver.isPlanExecute(for: "conv-fast-1"))
        XCTAssertFalse(resolver.isPlanExecute(for: "conv-missing"))

        let resolved = try XCTUnwrap(
            resolver.resolveActiveConversation(windowTitle: nil, routeSignal: .conversation(id: "conv-fast-1"))
        )
        XCTAssertEqual(resolved.conversationId, "conv-fast-1")
        XCTAssertEqual(resolved.title, "直锁快路径验证")
        XCTAssertEqual(resolved.lastUserViewTimeSec, 1_795_100_000.5, accuracy: 0.001)
        XCTAssertEqual(resolved.dbModifiedTimeSec, 1_795_100_120, accuracy: 1.0)
        XCTAssertEqual(resolved.preselectedModelId, 1535)
        XCTAssertTrue(resolved.isPlanExecute)
        XCTAssertTrue(resolved.matchedByWindowTitle)

        let missingResolved = try XCTUnwrap(
            resolver.resolveActiveConversation(windowTitle: nil, routeSignal: .conversation(id: "deadbeef-1234"))
        )
        XCTAssertEqual(missingResolved.conversationId, "deadbeef-1234")
        XCTAssertEqual(missingResolved.title, "deadbeef")
        XCTAssertFalse(missingResolved.isPlanExecute)
    }

    private func writeDummyDB(id: String, mtime: TimeInterval) throws {
        let dbURL = tempDirURL
            .appendingPathComponent("conversations")
            .appendingPathComponent("\(id).db")
        try Data().write(to: dbURL)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: mtime)],
            ofItemAtPath: dbURL.path
        )
    }
}
