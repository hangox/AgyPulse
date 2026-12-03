import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 弹窗纯几何防误报、双轨自定义配置渲染、脚本协议/ANSI兜底及异步超时执行测试
final class ComposerStatusBarCustomConfigTests: XCTestCase {
    private let fixedNow = Date(timeIntervalSince1970: 1_795_400_000)

    func testPopupOverlapGeometryHitsSearchProjectsAndRejectsParents() {
        let host = CGRect(x: 0, y: 30, width: 1400, height: 900)
        let composer = CGRect(x: 240, y: 760, width: 720, height: 84)
        let expectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: composer,
            barHeight: 26
        )

        // 左侧 Search Projects 浮层弹窗压到状态条左半边，必须命中
        let projectPickerPopup = CGRect(x: 244, y: 380, width: 280, height: 390)
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isPopupOverlayRect(
                projectPickerPopup,
                overlapping: expectedZone,
                composerQuartz: composer,
                hostQuartz: host
            )
        )

        // 同时包裹着输入盒自身的侧栏分栏容器必须排除
        let parentWrapper = CGRect(x: 220, y: 680, width: 760, height: 200)
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isPopupOverlayRect(
                parentWrapper,
                overlapping: expectedZone,
                composerQuartz: composer,
                hostQuartz: host
            )
        )

        // 宽度超过宿主 85% 的全屏容器必须排除
        let giantOverlay = CGRect(x: 20, y: 400, width: 1300, height: 360)
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isPopupOverlayRect(
                giantOverlay,
                overlapping: expectedZone,
                composerQuartz: composer,
                hostQuartz: host
            )
        )

        // 不相交的高处菜单必须排除
        let farTopMenu = CGRect(x: 260, y: 120, width: 260, height: 200)
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isPopupOverlayRect(
                farTopMenu,
                overlapping: expectedZone,
                composerQuartz: composer,
                hostQuartz: host
            )
        )
    }

    func testCustomConfigDecodingAndBoundsClamping() throws {
        let json = """
        {
          "version": 1,
          "enabled": true,
          "timeoutMs": 50,
          "minIntervalMs": 99999,
          "style": {
            "rowHeight": 99,
            "cornerRadius": 1,
            "fontSize": 22,
            "maxWidth": 3000,
            "backgroundTintHex": "#10B981",
            "borderTintHex": { "light": "#111111", "dark": "#EEEEEE" }
          }
        }
        """
        let config = try ComposerStatusBarConfig.decode(from: Data(json.utf8))
        XCTAssertEqual(config.clampedTimeoutMs, 300)
        XCTAssertEqual(config.clampedMinIntervalMs, 5000)

        let style = config.style?.resolvedStyleSpec()
        XCTAssertEqual(style?.rowHeight, 36)
        XCTAssertEqual(style?.cornerRadius, 4)
        XCTAssertEqual(style?.fontSize, 14)
        XCTAssertEqual(style?.maxWidth, 2400)
        XCTAssertEqual(style?.backgroundTintHex?.resolvedHex(isDark: true), "#10B981")
        XCTAssertEqual(style?.borderTintHex?.resolvedHex(isDark: false), "#111111")
        XCTAssertEqual(style?.borderTintHex?.resolvedHex(isDark: true), "#EEEEEE")
    }

    func testDeclarativeMultiRowUsedQuotaClockAndTemplate() throws {
        let config = try ComposerStatusBarConfig.decode(from: Data(multiRowUsedClockJSON.utf8))
        let snapshot = makeSnapshot(
            sessionModel: "Gemini 2.5 Pro (XHigh)",
            preselectedModel: "Claude Opus 4 (High)",
            compactCount: 2,
            lastCompactDur: 58.0
        )

        let display = ComposerStatusBarDeclarativeRenderer.render(
            config: config,
            snapshot: snapshot,
            preferences: .defaultPreferences,
            availableWidth: 640,
            now: fixedNow
        )

        XCTAssertEqual(display.source, .declarativeJSON)
        XCTAssertEqual(display.rows.count, 2)
        XCTAssertEqual(display.computedBarHeight, 58)
        XCTAssertEqual(display.rows[0].leading.map(\.id), ["model", "context", "compact"])
        XCTAssertEqual(display.rows[0].leading[0].value, "Claude Opus 4 (High)")
        XCTAssertEqual(display.rows[0].leading[0].valueColorHex?.light, "#7CC7FF")
        XCTAssertEqual(display.rows[0].leading[2].value, "2(58s)")

        XCTAssertEqual(display.rows[1].leading.map(\.id), ["quota_5h", "quota_weekly", "text-1-2"])
        XCTAssertEqual(display.rows[1].leading[0].label, "Claude 5h")
        XCTAssertEqual(display.rows[1].leading[0].value, "用0%")
        XCTAssertEqual(display.rows[1].leading[1].value, "用85.0%")
        XCTAssertEqual(display.rows[1].leading[1].tone, .warning)
        XCTAssertEqual(display.rows[1].leading[2].value, "压2(58s)")
        XCTAssertEqual(display.rows[1].trailing.map(\.id), ["speed"])

        let layout = ComposerStatusBarLayoutCalculator.solveLayout(
            composerFrameCocoa: CGRect(x: 200, y: 120, width: 700, height: 60),
            hostFrameCocoa: CGRect(x: 0, y: 0, width: 1200, height: 800),
            barHeight: display.computedBarHeight
        )
        XCTAssertEqual(layout?.barFrameCocoa.height, 58)
        XCTAssertEqual(layout?.barFrameCocoa.minY, 186)

        let intDisplay = ComposerStatusBarDeclarativeRenderer.render(
            config: config, snapshot: snapshot,
            preferences: DropletDisplayPreferences(showQuotaDecimals: false), availableWidth: 640, now: fixedNow
        )
        XCTAssertEqual(intDisplay.rows[1].leading[1].value, "用85%")
    }

    func testScriptProtocolInputAndStdoutAnsiFallback() throws {
        let snap = makeSnapshot(sessionModel: "Gemini 2.5 Pro", preselectedModel: nil, compactCount: 1, lastCompactDur: 42)
        let input = ComposerStatusBarScriptInput.make(
            snapshot: snap,
            preferences: .defaultPreferences,
            availableWidth: 680,
            isDark: true,
            now: fixedNow
        )
        let encoded = try JSONEncoder().encode(input)
        let rawObj = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        XCTAssertEqual(rawObj?["schema_version"] as? Int, 1)
        let compact = rawObj?["compact"] as? [String: Any]
        XCTAssertEqual(compact?["count"] as? Int, 1)
        XCTAssertEqual(compact?["last_duration_sec"] as? Double, 42)

        let jsonOut = #"{"rows":[{"items":[{"label":"配额","value":"用7%","tone":"healthy"},{"value":"99 t/s","align":"right"}]}]}"#
        let parsedJson = ComposerStatusBarScriptOutput.parseStdout(
            jsonOut, fallbackActivity: .idle, fallbackTooltip: "tip", baseStyle: .defaultStyle
        )
        XCTAssertEqual(parsedJson?.source, .externalCommand)
        XCTAssertEqual(parsedJson?.rows.first?.leading.first?.value, "用7%")
        XCTAssertEqual(parsedJson?.rows.first?.trailing.first?.value, "99 t/s")

        let esc = "\u{1B}"
        let ansiOut = "\(esc)]8;;file:///tmp\(esc)\\\(esc)[38;2;124;199;255m主项目\(esc)[0m ｜ \(esc)[32m剩92%\(esc)[0m\n压缩:1(42s)"
        let parsedAnsi = ComposerStatusBarScriptOutput.parseStdout(
            ansiOut, fallbackActivity: .streaming, fallbackTooltip: "tip", baseStyle: .defaultStyle
        )
        XCTAssertEqual(parsedAnsi?.rows.count, 2)
        XCTAssertEqual(parsedAnsi?.rows[0].leading.map(\.value), ["主项目", "剩92%"])
        XCTAssertEqual(parsedAnsi?.rows[0].leading[0].valueColorHex?.dark, "#7CC7FF")
        XCTAssertEqual(parsedAnsi?.rows[1].leading[0].value, "压缩:1(42s)")

        XCTAssertNil(
            ComposerStatusBarScriptOutput.parseStdout(
                "{broken", fallbackActivity: .idle, fallbackTooltip: "t", baseStyle: .defaultStyle
            )
        )
        XCTAssertNil(
            ComposerStatusBarScriptOutput.parseStdout(
                "   \n ", fallbackActivity: .idle, fallbackTooltip: "t", baseStyle: .defaultStyle
            )
        )
    }

    func testScriptRunnerAndBootstrapLifecycle() async throws {
        let runner = ComposerStatusBarScriptRunner()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("agypulse-runner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let okOut = try await runner.execute(
            command: "cat >/dev/null; printf '{\"segments\":[{\"value\":\"OK\",\"tone\":\"healthy\"}]}'",
            inputJSON: Data("{\"hello\":1}".utf8),
            timeoutMs: 1200,
            configDirectory: tempDir
        )
        XCTAssertTrue(okOut.contains("\"OK\""))

        do {
            _ = try await runner.execute(command: "sleep 2", inputJSON: Data(), timeoutMs: 300, configDirectory: tempDir)
            XCTFail("Expected timeout error")
        } catch let error as ComposerStatusBarScriptError {
            XCTAssertEqual(error, .timedOut(300))
        }

        do {
            _ = try await runner.execute(command: "echo boom >&2; exit 7", inputJSON: Data(), timeoutMs: 1200, configDirectory: tempDir)
            XCTFail("Expected nonZeroExit")
        } catch let error as ComposerStatusBarScriptError {
            XCTAssertEqual(error, .nonZeroExit(7, "boom"))
        }

        let scriptURL = try ComposerStatusBarConfigBootstrap.ensureSampleScriptAndEnable(homeDir: tempDir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: scriptURL.path))
        let cfgURL = ComposerStatusBarConfigPaths.configFileURL(homeDir: tempDir)
        let cfg = try ComposerStatusBarConfig.decode(from: Data(contentsOf: cfgURL))
        XCTAssertTrue(cfg.isEffectivelyEnabled)
        XCTAssertNotNil(cfg.resolvedCommandScriptURL(configDir: cfgURL.deletingLastPathComponent()))

        try ComposerStatusBarConfigBootstrap.disableCustomConfig(homeDir: tempDir)
        let disabledCfg = try ComposerStatusBarConfig.decode(from: Data(contentsOf: cfgURL))
        XCTAssertFalse(disabledCfg.isEffectivelyEnabled)
    }

    func testModelMenuOverlayGeometryOverlapsExpectedStatusBarZone() {
        let hostQuartz = CGRect(x: 0, y: 30, width: 2560, height: 1363)
        let composerQuartz = CGRect(x: 446, y: 1287, width: 768, height: 82)
        let expectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: composerQuartz,
            barHeight: 28
        )
        // Model 选择器弹层（宽 340、高 420）向上覆盖状态条并部分落入输入框左上触发按钮区
        let modelMenuRect = CGRect(x: 460, y: 920, width: 340, height: 420)
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isPopupOverlayRect(
                modelMenuRect,
                overlapping: expectedZone,
                composerQuartz: composerQuartz,
                hostQuartz: hostQuartz
            )
        )
    }

    func testPrimaryAppRootContainerDetection() {
        let hostQuartz = CGRect(x: 0, y: 30, width: 2560, height: 1363)
        let composerQuartz = CGRect(x: 446, y: 1287, width: 768, height: 82)

        XCTAssertTrue(ComposerPopupOverlapGeometry.isPrimaryAppRootContainer(
            domId: "root", frameQuartz: hostQuartz, composerQuartz: composerQuartz,
            hostQuartz: hostQuartz, isFirstChild: true, hasExplicitPopupSemantics: false
        ))
        XCTAssertTrue(ComposerPopupOverlapGeometry.isPrimaryAppRootContainer(
            domId: "", frameQuartz: hostQuartz, composerQuartz: composerQuartz,
            hostQuartz: hostQuartz, isFirstChild: true, hasExplicitPopupSemantics: false
        ))
        XCTAssertFalse(ComposerPopupOverlapGeometry.isPrimaryAppRootContainer(
            domId: ":r16a9:", frameQuartz: CGRect(x: 385, y: 977, width: 274, height: 90), composerQuartz: composerQuartz,
            hostQuartz: hostQuartz, isFirstChild: false, hasExplicitPopupSemantics: false
        ))
        XCTAssertFalse(ComposerPopupOverlapGeometry.isPrimaryAppRootContainer(
            domId: "", frameQuartz: hostQuartz, composerQuartz: composerQuartz,
            hostQuartz: hostQuartz, isFirstChild: false, hasExplicitPopupSemantics: false
        ))
        XCTAssertFalse(ComposerPopupOverlapGeometry.isPrimaryAppRootContainer(
            domId: "", frameQuartz: hostQuartz, composerQuartz: composerQuartz,
            hostQuartz: hostQuartz, isFirstChild: true, hasExplicitPopupSemantics: true
        ))
    }

    func testPortalIgnoreFilters() {
        XCTAssertTrue(ComposerPopupOverlapGeometry.shouldIgnorePortalNode(
            role: "AXGroup", subrole: "AXEmptyGroup", domId: "", classList: []
        ))
        XCTAssertTrue(ComposerPopupOverlapGeometry.shouldIgnorePortalNode(
            role: "AXGroup", subrole: "", domId: "", classList: ["sr-only"]
        ))
        XCTAssertTrue(ComposerPopupOverlapGeometry.shouldIgnorePortalNode(
            role: "AXGroup", subrole: "", domId: "a11y-live-announcer", classList: []
        ))
        XCTAssertFalse(ComposerPopupOverlapGeometry.shouldIgnorePortalNode(
            role: "AXGroup", subrole: "", domId: "", classList: ["agy-overlay", "surface-glass"]
        ))
        XCTAssertFalse(ComposerPopupOverlapGeometry.shouldIgnorePortalNode(
            role: "AXGroup", subrole: "", domId: ":r16a9:", classList: []
        ))
    }
}

private extension ComposerStatusBarCustomConfigTests {
    var multiRowUsedClockJSON: String {
        """
        {
          "version": 1,
          "style": { "rowHeight": 24, "rowSpacing": 2, "verticalPadding": 4 },
          "options": {
            "quotaDisplay": "used",
            "quotaResetFormat": "clock",
            "quotaModelPriority": "preselectedFirst",
            "contextCapMode": "practical512k"
          },
          "rows": [
            {
              "items": [
                { "type": "model", "color": "#7CC7FF" },
                { "type": "context", "showDetail": true },
                { "type": "compact", "hideWhenZero": true }
              ]
            },
            {
              "items": [
                { "type": "quota_5h", "showDetail": true },
                { "type": "quota_weekly", "showDetail": true },
                { "type": "text", "text": "压{{compact_count}}({{compact_duration}})" },
                { "type": "session", "minWidth": 700 },
                { "type": "speed", "align": "right" }
              ]
            }
          ]
        }
        """
    }

    func makeSnapshot(
        sessionModel: String,
        preselectedModel: String?,
        compactCount: Int,
        lastCompactDur: Double?
    ) -> TelemetrySnapshot {
        let step = StepMetrics(
            idx: 1, modelId: 1437, modelLabel: sessionModel, ttftSec: 1.0, streamSec: 2.0, totalSec: 3.0,
            inputTokens: 5000, cachedTokens: 200_000, contextTokens: 205_000, thinkingTokens: 0,
            candidateTokens: 0, outputTokens: 200, streamTps: 100.0, e2eTps: 66.0, displayTps: 100.0,
            isOneShot: false, actions: [], thinkingPreview: ""
        )
        let summary = ConversationSummaryMetrics(
            stepCount: 1, latestStreamTps: 100.0, latestE2eTps: 66.0, latestTtftSec: 1.0,
            latestContextTokens: 205_000, latestOutputTokens: 200, avgStreamTps: 100.0,
            avgE2eTps: 66.0, peakStreamTps: 100.0, sumInput: 5000, sumCached: 200_000,
            sumOutput: 200, sumThink: 0, sumCandidate: 0, cacheHitRate: 97.5,
            totalDurationSec: 3.0, compactCount: compactCount, lastCompactDurationSec: lastCompactDur
        )
        let stats = ConversationStatsSnapshot(
            conversationId: "conv-custom", exists: true, activeModel: sessionModel,
            modelsUsed: [sessionModel], liveActivity: .idleWaiting, steps: [step], trendSteps: [],
            totalSteps: 1, hasMoreSteps: false, cappedByMaxLimit: false, appliedLimit: 40,
            maxStepLimit: 2000, stepsFingerprint: "fp-custom", summary: summary, orchestrator: nil
        )
        let quotas = [
            QuotaBucket(id: "gemini-5h", group: "Gemini", window: "5h", remainingPct: 90,
                        resetTime: ISO8601DateFormatter().string(from: fixedNow.addingTimeInterval(3600))),
            QuotaBucket(id: "3p-5h", group: "Claude", window: "5h", remainingPct: 100,
                        resetTime: ISO8601DateFormatter().string(from: fixedNow.addingTimeInterval(300))),
            QuotaBucket(id: "3p-weekly", group: "Claude", window: "weekly", remainingPct: 15,
                        resetTime: ISO8601DateFormatter().string(from: fixedNow.addingTimeInterval(4 * 86400))),
        ]
        return TelemetrySnapshot(
            conversationId: "conv-custom", conversationTitle: "自定义测试",
            preselectedModelLabel: preselectedModel, recentConversations: [],
            stats: stats, quotas: quotas, timestampMs: 0
        )
    }
}
