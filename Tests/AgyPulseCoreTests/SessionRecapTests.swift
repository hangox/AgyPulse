import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// 静态会话回顾（Recap）偏好、磁盘缓存、密钥权限、上下文提取与播报协调器全链路单元测试
final class SessionRecapTests: XCTestCase {
    func testPreferencesDefaultsRoundTripClampingAndBackwardCompatibility() throws {
        let suiteName = "com.agypulse.recap.prefs.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SessionRecapPreferencesStore(userDefaults: defaults)
        func loadJSON(_ raw: String) -> SessionRecapPreferences {
            defaults.set(Data(raw.utf8), forKey: SessionRecapPreferencesStore.defaultStorageKey)
            return store.load()
        }

        let defaultsLoaded = store.load()
        XCTAssertTrue(defaultsLoaded.isEnabled)
        XCTAssertEqual(defaultsLoaded.agyModel, "gemini-2.5-flash-low")
        XCTAssertEqual(defaultsLoaded.dismissMode, .untilFirstMessage)
        XCTAssertNil(defaultsLoaded.effectiveHoldDurationSec)
        XCTAssertEqual(SessionRecapHoldOption.from(preferences: defaultsLoaded), .untilFirstMessage)

        let custom = SessionRecapPreferences(
            isEnabled: false, engineMode: .openAICompatible, agyCLIPath: "/custom/agy",
            agyModel: "gemini-2.5-pro-low", openAIBaseURL: "https://api.example.com/v1",
            openAIModel: "gpt-4o-mini", pregenerateOnIdle: false,
            holdDurationSec: 6.0, agyAutoFallbackEnabled: false, dismissMode: .fixedDuration
        )
        store.save(custom)
        let loadedCustom = store.load()
        XCTAssertEqual(loadedCustom, custom)
        XCTAssertEqual(loadedCustom.effectiveHoldDurationSec ?? 0, 6.0, accuracy: 0.001)
        XCTAssertEqual(SessionRecapHoldOption.from(preferences: loadedCustom), .seconds6)

        // 旧版缺少新字段或原默认 4.5s 时迁移至「直到发出新消息」并回写；非默认秒数保留固定时长
        let migrated = loadJSON(#"{"isEnabled":true}"#)
        XCTAssertTrue(migrated.engineMode == .antigravityCLI && migrated.dismissMode == .untilFirstMessage)
        XCTAssertNil(migrated.effectiveHoldDurationSec)
        XCTAssertEqual(loadJSON(#"{"isEnabled":true,"holdDurationSec":4.5}"#).dismissMode, .untilFirstMessage)
        let rawData = defaults.data(forKey: SessionRecapPreferencesStore.defaultStorageKey)
        let rawObj = rawData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        XCTAssertEqual(rawObj?["dismissMode"] as? String, "untilFirstMessage")
        let keptFixed = loadJSON(#"{"isEnabled":true,"holdDurationSec":6.0}"#)
        XCTAssertEqual(keptFixed.dismissMode, .fixedDuration)
        XCTAssertEqual(keptFixed.effectiveHoldDurationSec ?? 0, 6.0, accuracy: 0.001)

        // 旧版默认 gpt-oss-120b-medium 自动迁移至 gemini-2.5-flash-low，手动选定或新版显式选回保留原值
        let autoMigrated = loadJSON(#"{"isEnabled":true,"agyModel":"gpt-oss-120b-medium"}"#)
        XCTAssertEqual(autoMigrated.agyModel, "gemini-2.5-flash-low")
        XCTAssertTrue(autoMigrated.agyAutoFallbackEnabled)
        XCTAssertEqual(loadJSON(#"{"isEnabled":true,"agyModel":"gemini-2.5-pro-low"}"#).agyModel, "gemini-2.5-pro-low")
        let explicitLegacy = #"{"isEnabled":true,"agyModel":"gpt-oss-120b-medium","agyAutoFallbackEnabled":true}"#
        XCTAssertEqual(loadJSON(explicitLegacy).agyModel, "gpt-oss-120b-medium")

        XCTAssertEqual(SessionRecapPreferences.clampHoldDuration(0.2), 2.0, accuracy: 0.001)
        XCTAssertEqual(SessionRecapPreferences.clampHoldDuration(99.0), 10.0, accuracy: 0.001)
        XCTAssertEqual(SessionRecapPreferences.clampHoldDuration(.nan), 4.5, accuracy: 0.001)
    }

    func testCacheStoreHitsInvalidatesOnStepChangeAndEnforcesLRU() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("recap-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.trashItem(at: tmpDir, resultingItemURL: nil) }

        let cacheFile = tmpDir.appendingPathComponent("recap-cache.json")
        let store = SessionRecapCacheStore(fileURL: cacheFile, maxEntries: 2)

        store.save(SessionRecapCacheEntry(
            conversationId: "conv-1", lastStepIdx: 10, summary: "第一条总结", engineLabel: "agy", updatedAtEpochSec: 100
        ))
        store.save(SessionRecapCacheEntry(
            conversationId: "conv-2", lastStepIdx: 20, summary: "第二条总结", engineLabel: "agy", updatedAtEpochSec: 200
        ))
        XCTAssertEqual(store.entryCount(), 2)

        // 命中 conv-1（将其刷新为最新 LRU）
        XCTAssertEqual(store.lookup(conversationId: "conv-1", lastStepIdx: 10)?.summary, "第一条总结")
        // lastStepIdx 推进后精准失效
        XCTAssertNil(store.lookup(conversationId: "conv-1", lastStepIdx: 11))

        // 写入第 3 条应淘汰最久未用的 conv-2
        store.save(SessionRecapCacheEntry(
            conversationId: "conv-3", lastStepIdx: 30, summary: "第三条总结", engineLabel: "api", updatedAtEpochSec: 300
        ))
        XCTAssertEqual(store.entryCount(), 2)
        XCTAssertNil(store.lookup(conversationId: "conv-2", lastStepIdx: 20))

        // 重新从磁盘加载持久化文件应保留 conv-1 与 conv-3
        let reloaded = SessionRecapCacheStore(fileURL: cacheFile, maxEntries: 2)
        XCTAssertEqual(reloaded.lookup(conversationId: "conv-3", lastStepIdx: 30)?.summary, "第三条总结")

        reloaded.clearAll()
        XCTAssertEqual(reloaded.entryCount(), 0)
    }

    func testSecretStoreSetsOwnerOnlyPosixPermissions() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("recap-secret-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.trashItem(at: tmpDir, resultingItemURL: nil) }

        let secretFile = tmpDir.appendingPathComponent("recap-secrets.json")
        let store = SessionRecapSecretStore(fileURL: secretFile)
        store.saveOpenAIAPIKey("  sk-test-12345  ")
        XCTAssertEqual(store.loadOpenAIAPIKey(), "sk-test-12345")

        let attrs = try FileManager.default.attributesOfItem(atPath: secretFile.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(perms & 0o777, 0o600)
    }

    func testContextExtractionPromptAndPayloadFactoriesFromSQLite() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("recap-sqlite-\(UUID().uuidString)")
        let convDir = tmpDir.appendingPathComponent("conversations")
        try FileManager.default.createDirectory(at: convDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.trashItem(at: tmpDir, resultingItemURL: nil) }

        let convId = "conv-recap-sample-01"
        try createSummariesDB(
            at: tmpDir.appendingPathComponent("conversation_summaries.db"),
            convId: convId,
            workspaceURIs: #"["file:///Users/dev/Projects/AgyPulse"]"#,
            lastModified: "2026-11-23 13:50:00+00:00"
        )
        try createStepsDB(at: convDir.appendingPathComponent("\(convId).db"))

        let snapshot = makeSampleTelemetrySnapshot(convId: convId, title: "Agy主要开发")
        let nowEpoch = ISO8601DateFormatter().date(from: "2026-11-23T14:02:00Z")?.timeIntervalSince1970 ?? 0
        let context = try XCTUnwrap(
            SessionRecapContextExtractor.extract(
                snapshot: snapshot,
                contextCapMode: .practical500k,
                antigravityDir: tmpDir,
                nowEpochSec: nowEpoch
            )
        )

        XCTAssertEqual(context.workspaceName, "AgyPulse")
        XCTAssertEqual(context.lastStepIdx, 38)
        XCTAssertEqual(context.lastUserPrompt, "帮我排查切会话闪烁并加静态回顾卡片")
        XCTAssertEqual(context.lastActionBadge, "回复")
        XCTAssertEqual(context.severity, .elevated)

        let prompt = SessionRecapContextExtractor.buildPrompt(from: context)
        XCTAssertTrue(prompt.contains("Agy主要开发"))
        XCTAssertTrue(prompt.contains("帮我排查切会话闪烁"))

        let localLoading = SessionRecapContextExtractor.makeLocalFallbackPayload(
            from: context, nowEpochSec: nowEpoch, isLoading: true
        )
        XCTAssertNil(localLoading.narrativeText)
        XCTAssertEqual(localLoading.rightMeta, "整理回顾中…")
        XCTAssertTrue(localLoading.isLoading)

        let narrative = SessionRecapContextExtractor.makeNarrativePayload(
            from: context, summary: "已完成无闪改造。请切会话验证气泡。", nowEpochSec: nowEpoch
        )
        XCTAssertEqual(narrative.narrativeText, "已完成无闪改造。请切会话验证气泡。")
        XCTAssertEqual(narrative.rightMeta, "AgyPulse · 12m前")
        XCTAssertEqual(narrative.footerPrefix, "2.5 Pro · 双相 · 38步")
        XCTAssertEqual(narrative.contextSeverity, .elevated)
    }

    func testEmptyPromptFallbackOmitsAskText() {
        let context = SessionRecapContext(
            conversationId: "empty-prompt-session",
            title: "无提问会话",
            workspaceName: "AgyPulse",
            lastModifiedEpochSec: 1_000,
            lastStepIdx: 3,
            totalSteps: 3,
            activeModelShort: "2.5 Pro",
            isPlanExecute: false,
            contextTokens: 1_000,
            contextRatio: 0.1,
            severity: .normal,
            lastUserPrompt: "",
            lastActionBadge: "回复",
            lastActionSummary: "已完成初始化",
            recentTurns: []
        )
        let fallback = SessionRecapContextExtractor.makeLocalFallbackPayload(
            from: context, nowEpochSec: 1_060, isLoading: false
        )
        XCTAssertNil(fallback.askText)
        XCTAssertEqual(fallback.answerText, "已完成初始化")
    }

    func testSanitizerRelativeAgeAndOpenAIURLNormalization() {
        XCTAssertEqual(
            SessionRecapGenerator.sanitizeRecapOutput("回顾：**已完成修复**\n请测试"),
            "已完成修复 请测试"
        )
        XCTAssertEqual(SessionRecapContextExtractor.formatRelativeAge(modifiedEpochSec: 0, nowEpochSec: 10_800), "刚刚")
        XCTAssertEqual(SessionRecapContextExtractor.formatRelativeAge(modifiedEpochSec: 970, nowEpochSec: 1000), "刚刚")
        XCTAssertEqual(SessionRecapContextExtractor.formatRelativeAge(modifiedEpochSec: 100, nowEpochSec: 820), "12m前")
        XCTAssertEqual(SessionRecapContextExtractor.formatRelativeAge(modifiedEpochSec: 100, nowEpochSec: 10_900), "3h前")
        XCTAssertEqual(SessionRecapContextExtractor.formatRelativeAge(modifiedEpochSec: 100, nowEpochSec: 100_000), "昨天")

        XCTAssertEqual(
            SessionRecapGenerator.normalizeOpenAIChatCompletionsURL("https://api.example.com/")?.absoluteString,
            "https://api.example.com/v1/chat/completions"
        )
        XCTAssertEqual(
            SessionRecapGenerator.normalizeOpenAIChatCompletionsURL("https://api.example.com/v1")?.absoluteString,
            "https://api.example.com/v1/chat/completions"
        )
        XCTAssertEqual(
            SessionRecapGenerator.normalizeOpenAIChatCompletionsURL("https://api.example.com/v1/chat/completions")?.absoluteString,
            "https://api.example.com/v1/chat/completions"
        )
        XCTAssertNil(SessionRecapGenerator.normalizeOpenAIChatCompletionsURL("ftp://bad.host"))

        let agyArgs = SessionRecapGenerator.buildAgyArguments(prompt: "hi", model: "gpt-oss-120b-medium")
        XCTAssertTrue(agyArgs.contains("--disable-slash-commands"))
        XCTAssertTrue(agyArgs.contains("--settings"))
        XCTAssertTrue(agyArgs.contains(#"{"notifications":false,"statusLine":{"enabled":false}}"#))
        XCTAssertTrue(agyArgs.contains("--output-format"))
        XCTAssertTrue(agyArgs.contains("json"))
        XCTAssertTrue(agyArgs.contains("--log-file"))
        XCTAssertTrue(agyArgs.contains("/dev/null"))
    }

    func testParseAgyPrintJSONOutputExtractsTextAndConversationIdAndFallsBackToPlainText() {
        let jsonRaw = #"{"conversation_id":"e9625f40-4482-42b2-a7c0-d0f9617cdcf1","status":"SUCCESS","response":"已完成修复。请验证。\n"}"#
        let parsed = SessionRecapGenerator.parseAgyPrintJSONOutput(jsonRaw)
        XCTAssertEqual(parsed.text, "已完成修复。请验证。\n")
        XCTAssertEqual(parsed.conversationId, "e9625f40-4482-42b2-a7c0-d0f9617cdcf1")

        let noisyRaw = """
        warning: something minor
        {"session_id":"11111111-2222-3333-4444-555555555555","result":"降级结果"}
        """
        let parsedNoisy = SessionRecapGenerator.parseAgyPrintJSONOutput(noisyRaw)
        XCTAssertEqual(parsedNoisy.text, "降级结果")
        XCTAssertEqual(parsedNoisy.conversationId, "11111111-2222-3333-4444-555555555555")

        let plain = "纯文本摘要输出"
        let parsedPlain = SessionRecapGenerator.parseAgyPrintJSONOutput(plain)
        XCTAssertEqual(parsedPlain.text, plain)
        XCTAssertNil(parsedPlain.conversationId)
    }

    func testFeedCoordinatorUpgradesHoldDurationAndYieldsOnLiveActivity() {
        var coordinator = DropletTaskHintFeedCoordinator()
        let initialPayload = DropletRecapPayload(
            title: "Agy主要开发", rightMeta: "整理回顾中…", isLoading: true,
            askText: "排查闪烁", answerBadge: "回复", answerText: "已部署",
            footerPrefix: "2.5 Pro · 38步", contextText: "上下文 182k (36%)", contextSeverity: .normal
        )
        coordinator.triggerSessionSwitchHint(
            sessionKey: "conv-1", title: "Agy主要开发", token: 1,
            nowSec: 10.0, recapPayload: initialPayload, holdSec: 4.5
        )

        // 验证 4.5s 停留时长不会在旧版 1.8+0.5=2.3s 后被误清除
        let atThreeSec = coordinator.resolve(
            activity: .idleWaiting, nowSec: 13.5, isEnabled: true, isExpanded: false, isDragging: false
        )
        XCTAssertEqual(atThreeSec.hint?.badge, "切换")
        XCTAssertEqual(atThreeSec.hint?.recapPayload?.isLoading, true)

        // 原地升级为叙事回顾并重置计时
        let upgradedPayload = DropletRecapPayload(
            title: "Agy主要开发", rightMeta: "AgyPulse · 12m前", isLoading: false,
            narrativeText: "已完成无闪升级，下一步请验证。",
            footerPrefix: "2.5 Pro · 38步", contextText: "上下文 182k (36%)", contextSeverity: .normal
        )
        coordinator.updateSessionSwitchHintIfMatching(
            sessionKey: "conv-1", recapPayload: upgradedPayload, holdSec: 4.5, nowSec: 13.6
        )

        let upgradedRes = coordinator.resolve(
            activity: .idleWaiting, nowSec: 17.5, isEnabled: true, isExpanded: false, isDragging: false
        )
        XCTAssertEqual(upgradedRes.hint?.badge, "回顾")
        XCTAssertEqual(upgradedRes.hint?.recapPayload?.narrativeText, "已完成无闪升级，下一步请验证。")

        // 进入活跃工作态立即让位
        let active = LiveActivity(state: .thinking, stepIdx: 39, title: "思考", elapsedSec: 0.8)
        let preempted = coordinator.resolve(
            activity: active, nowSec: 17.8, isEnabled: true, isExpanded: false, isDragging: false
        )
        XCTAssertEqual(preempted.hint?.badge, "思考")
        XCTAssertNil(preempted.hint?.recapPayload)
    }
}

private extension SessionRecapTests {
    func makeSampleTelemetrySnapshot(convId: String, title: String) -> TelemetrySnapshot {
        let action = ToolAction(kind: .reply, badge: "回复", text: "已修复闪烁问题并双端部署", detail: "")
        let step = StepMetrics(
            idx: 38, modelId: 102, modelLabel: "Gemini 2.5 Pro (Med)",
            ttftSec: 0.4, streamSec: 1.2, totalSec: 1.6,
            inputTokens: 1000, cachedTokens: 379_000, contextTokens: 380_000,
            thinkingTokens: 120, candidateTokens: 200, outputTokens: 320,
            streamTps: 180.0, e2eTps: 150.0, displayTps: 180.0,
            isOneShot: false, actions: [action], thinkingPreview: ""
        )
        let summary = ConversationSummaryMetrics(
            stepCount: 38, latestStreamTps: 180, latestE2eTps: 150, latestTtftSec: 0.4,
            latestContextTokens: 380_000, latestOutputTokens: 320, avgStreamTps: 160,
            avgE2eTps: 140, peakStreamTps: 210, sumInput: 20_000, sumCached: 500_000,
            sumOutput: 8000, sumThink: 2000, sumCandidate: 6000, cacheHitRate: 96.0
        )
        let orch = OrchestratorSessionInfo(
            phase: .executing, primaryModelLabel: "Gemini 2.5 Pro (Med)", currentStepModelLabel: "Gemini 2.5 Pro (Med)"
        )
        let stats = ConversationStatsSnapshot(
            conversationId: convId, exists: true, activeModel: "Gemini 2.5 Pro (Med)",
            modelsUsed: ["Gemini 2.5 Pro (Med)"], liveActivity: .idleWaiting,
            steps: [step], trendSteps: [step], totalSteps: 38, hasMoreSteps: false,
            cappedByMaxLimit: false, appliedLimit: 40, maxStepLimit: 2000,
            stepsFingerprint: "\(convId):38", summary: summary, orchestrator: orch
        )
        return TelemetrySnapshot(
            conversationId: convId, conversationTitle: title,
            recentConversations: [], stats: stats, quotas: [], timestampMs: 1_795_442_400_000
        )
    }

    func createSummariesDB(at url: URL, convId: String, workspaceURIs: String, lastModified: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let createSQL = """
        CREATE TABLE conversation_summaries (
            conversation_id text PRIMARY KEY,
            workspace_uris text,
            last_modified_time datetime
        );
        """
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)
        let insertSQL = "INSERT INTO conversation_summaries VALUES (?, ?, ?);"
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, convId, -1, transient)
        sqlite3_bind_text(stmt, 2, workspaceURIs, -1, transient)
        sqlite3_bind_text(stmt, 3, lastModified, -1, transient)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
    }

    func createStepsDB(at url: URL) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let createSQL = "CREATE TABLE steps (idx INTEGER PRIMARY KEY, step_type INTEGER, status INTEGER, metadata BLOB, step_payload BLOB);"
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)

        try insertStep(db: db, idx: 37, stepType: 14, payload: encodeNestedString(outerField: 19, innerField: 2, text: "帮我排查切会话闪烁并加静态回顾卡片"))
        try insertStep(db: db, idx: 38, stepType: 15, payload: encodeNestedString(outerField: 20, innerField: 1, text: "已完成动态层级防压底改造并部署双端"))
    }

    func insertStep(db: OpaquePointer?, idx: Int, stepType: Int, payload: Data) throws {
        var stmt: OpaquePointer?
        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, ?, 3, X'', ?);"
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, sqlite3_int64(idx))
        sqlite3_bind_int64(stmt, 2, sqlite3_int64(stepType))
        _ = payload.withUnsafeBytes { ptr in
            sqlite3_bind_blob(stmt, 3, ptr.baseAddress, Int32(payload.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
    }

    func encodeNestedString(outerField: Int, innerField: Int, text: String) -> Data {
        let textBytes = Data(text.utf8)
        var inner = Data()
        inner.append(UInt8((innerField << 3) | 2))
        appendVarint(textBytes.count, to: &inner)
        inner.append(textBytes)

        var outer = Data()
        outer.append(contentsOf: encodeVarintField((outerField << 3) | 2))
        appendVarint(inner.count, to: &outer)
        outer.append(inner)
        return outer
    }

    func encodeVarintField(_ tag: Int) -> Data {
        var data = Data()
        appendVarint(tag, to: &data)
        return data
    }

    func appendVarint(_ value: Int, to data: inout Data) {
        var v = value
        while v >= 0x80 {
            data.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
        data.append(UInt8(v))
    }
}
