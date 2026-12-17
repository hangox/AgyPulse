import AppKit
import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// SemanticTokens 15 组色板、TelemetryCopyFormatter 与 SwiftUI->AppKit 穿透坐标转换单测
final class SemanticTokensAndFormatterTests: XCTestCase {
    func testAllFifteenSemanticTokensMatchFigmaHexAndAlpha() {
        XCTAssertEqual(SemanticTokens.allColorSpecs.count, 15)

        XCTAssertEqual(SemanticTokens.bgPopoverSpec.light.hexRGB, "#F7F8FA")
        XCTAssertEqual(SemanticTokens.bgPopoverSpec.dark.hexRGB, "#141821")
        XCTAssertEqual(SemanticTokens.bgCardSpec.light.hexRGB, "#FFFFFF")
        XCTAssertEqual(SemanticTokens.bgCardSpec.dark.hexRGB, "#1C2230")
        XCTAssertEqual(SemanticTokens.bgSubtleSpec.light.hexRGB, "#F1F5F9")
        XCTAssertEqual(SemanticTokens.bgSubtleSpec.dark.hexRGB, "#252D3E")
        XCTAssertEqual(SemanticTokens.bgPillSpec.light.hexRGB, "#FFFFFF")
        XCTAssertEqual(SemanticTokens.bgPillSpec.dark.hexRGB, "#1C2230")
        XCTAssertEqual(SemanticTokens.textPrimarySpec.light.hexRGB, "#0F172A")
        XCTAssertEqual(SemanticTokens.textPrimarySpec.dark.hexRGB, "#E8EDF5")
        XCTAssertEqual(SemanticTokens.textSecondarySpec.light.hexRGB, "#334155")
        XCTAssertEqual(SemanticTokens.textSecondarySpec.dark.hexRGB, "#A6B3C6")
        XCTAssertEqual(SemanticTokens.textMutedSpec.light.hexRGB, "#64748B")
        XCTAssertEqual(SemanticTokens.textMutedSpec.dark.hexRGB, "#738196")
        XCTAssertEqual(SemanticTokens.accentSpec.light.hexRGB, "#0B7AF0")
        XCTAssertEqual(SemanticTokens.accentSpec.dark.hexRGB, "#4DA3FF")
        XCTAssertEqual(SemanticTokens.accentTintSpec.light, RGBAColorSpec(red: 0x0B, green: 0x7A, blue: 0xF0, alpha: 0.12))
        XCTAssertEqual(SemanticTokens.accentTintSpec.dark, RGBAColorSpec(red: 0x4D, green: 0xA3, blue: 0xFF, alpha: 0.15))
        XCTAssertEqual(SemanticTokens.successSpec.light.hexRGB, "#10B981")
        XCTAssertEqual(SemanticTokens.successSpec.dark.hexRGB, "#30B87A")
        XCTAssertEqual(SemanticTokens.successTintSpec.light.alpha, 0.12, accuracy: 0.001)
        XCTAssertEqual(SemanticTokens.successTintSpec.dark.alpha, 0.15, accuracy: 0.001)
        XCTAssertEqual(SemanticTokens.warningSpec.light.hexRGB, "#D97706")
        XCTAssertEqual(SemanticTokens.warningSpec.dark.hexRGB, "#D99B26")
        XCTAssertEqual(SemanticTokens.warningTintSpec.light.alpha, 0.14, accuracy: 0.001)
        XCTAssertEqual(SemanticTokens.warningTintSpec.dark.alpha, 0.16, accuracy: 0.001)
        XCTAssertEqual(SemanticTokens.borderDefaultSpec.light, RGBAColorSpec(red: 0x0F, green: 0x17, blue: 0x29, alpha: 0.10))
        XCTAssertEqual(SemanticTokens.borderDefaultSpec.dark, RGBAColorSpec(red: 0xD2, green: 0xE0, blue: 0xF8, alpha: 0.14))
        XCTAssertEqual(SemanticTokens.borderDividerSpec.light.alpha, 0.07, accuracy: 0.001)
        XCTAssertEqual(SemanticTokens.borderDividerSpec.dark.alpha, 0.10, accuracy: 0.001)

        // 校验全部 15 组色值在浅色与深色下均存在明确差异，杜绝暗黑模式残留白底或刺眼纯白/荧光文字
        for pair in SemanticTokens.allColorSpecs {
            XCTAssertNotEqual(pair.light, pair.dark, "\(pair.name) 明暗色值不应相同")
        }
        XCTAssertNotEqual(SemanticTokens.textPrimarySpec.dark.hexRGB, "#FFFFFF")
        XCTAssertEqual(SemanticTokens.accentSpec.color(isDark: true), SemanticTokens.accentSpec.dark.color)
        XCTAssertEqual(SemanticTokens.accentSpec.color(isDark: false), SemanticTokens.accentSpec.light.color)
        let forbiddenGlareHex: Set<String> = ["#4ADE80", "#FDE047", "#FB7185"]
        XCTAssertFalse(forbiddenGlareHex.contains(DropletVisualTokens.darkNormalSpec.hexRGB))
        XCTAssertFalse(forbiddenGlareHex.contains(DropletVisualTokens.darkElevatedSpec.hexRGB))
        XCTAssertFalse(forbiddenGlareHex.contains(DropletVisualTokens.darkCriticalSpec.hexRGB))
    }

    func testDynamicNSColorResolvesDistinctLightAndDarkAppearance() throws {
        let lightApp = try XCTUnwrap(NSAppearance(named: .aqua))
        let darkApp = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let dynPopover = SemanticTokens.bgPopoverSpec.makeDynamicNSColor()

        var resolvedLightRed: CGFloat = 0
        lightApp.performAsCurrentDrawingAppearance {
            if let srgb = dynPopover.usingColorSpace(.sRGB) {
                resolvedLightRed = srgb.redComponent
            }
        }
        var resolvedDarkRed: CGFloat = 0
        darkApp.performAsCurrentDrawingAppearance {
            if let srgb = dynPopover.usingColorSpace(.sRGB) {
                resolvedDarkRed = srgb.redComponent
            }
        }

        XCTAssertEqual(resolvedLightRed, CGFloat(0xF7) / 255.0, accuracy: 0.01)
        XCTAssertEqual(resolvedDarkRed, CGFloat(0x14) / 255.0, accuracy: 0.01)

        XCTAssertEqual(SemanticTokens.radiusSm, 8)
        XCTAssertEqual(SemanticTokens.radiusMd, 10)
        XCTAssertEqual(SemanticTokens.radiusLg, 14)
        XCTAssertEqual(SemanticTokens.radiusPill, 999)
        XCTAssertEqual(SemanticTokens.space16, 16)
    }

    func testCompactTokensAndClipboardSummaryFormatting() {
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactTokens(0), "0")
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactTokens(622), "622")
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactTokens(40_500), "40.5k")
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactTokens(163_700), "163.7k")
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactTokens(1_240_000), "1.24M")

        let summary = ConversationSummaryMetrics(
            stepCount: 18,
            latestStreamTps: 115.2,
            latestE2eTps: 62.4,
            latestTtftSec: 2.1,
            latestContextTokens: 163_700,
            latestOutputTokens: 820,
            avgStreamTps: 108.0,
            avgE2eTps: 58.0,
            peakStreamTps: 142.3,
            sumInput: 15_000,
            sumCached: 148_700,
            sumOutput: 40_500,
            sumThink: 12_000,
            sumCandidate: 28_500,
            cacheHitRate: 90.8
        )
        let stats = ConversationStatsSnapshot(
            conversationId: "conv-1",
            exists: true,
            activeModel: "Orchestrator (Pro)",
            modelsUsed: ["Orchestrator (Pro)"],
            liveActivity: .idleWaiting,
            steps: [],
            trendSteps: [],
            totalSteps: 18,
            hasMoreSteps: false,
            cappedByMaxLimit: false,
            appliedLimit: 40,
            maxStepLimit: 2000,
            stepsFingerprint: "conv-1:18:18:820:0",
            summary: summary
        )

        let line = TelemetryCopyFormatter.formatClipboardSummary(stats: stats)
        XCTAssertEqual(
            line,
            "Orchestrator (Pro) | 115.2 tok/s | Out 40.5k | Ctx 163.7k (90.8% cache)"
        )
    }

    func testLocalizedVolumeTokensFormatting() {
        L10n.withLanguage(.zhHans) {
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(0), "0")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(622), "622")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(8_500), "8500")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(10_000), "1万")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(154_600), "15.5万")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(500_000), "50万")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(999_950), "100万")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(7_390_000), "739万")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(66_070_000), "6607万")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(91_940_000), "9194万")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(99_995_000), "1.00亿")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(1_564_840_000), "15.65亿")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(12_540_000_000), "125.4亿")

            // 上下文容量与阈值仍保留 k / M 行业习惯
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactTokens(154_600), "154.6k")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactThresholdTokens(500_000), "500k")
        }

        L10n.withLanguage(.english) {
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(0), "0")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(622), "622")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(40_500), "40.5k")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(91_940_000), "91.94M")
            XCTAssertEqual(TelemetryCopyFormatter.formatCompactVolumeTokens(1_564_840_000), "1.56B")
        }
    }

    func testOrchestratorDisplayModelAndClipboardFormatting() {
        XCTAssertEqual(
            TelemetryCopyFormatter.compactOrchestratorBaseModel("Gemini 2.5 Pro (XHigh)"),
            "2.5 Pro (XHigh)"
        )
        XCTAssertEqual(
            TelemetryCopyFormatter.compactOrchestratorBaseModel("Claude Opus 4 (High)"),
            "Opus 4 (High)"
        )

        var stats = ConversationStatsSnapshot.empty(conversationId: "orch-1")
        stats.activeModel = "Gemini 2.5 Pro (XHigh)"
        stats.orchestrator = OrchestratorSessionInfo(
            phase: .planning,
            primaryModelLabel: "Gemini 2.5 Pro (XHigh)",
            currentStepModelLabel: "Gemini 2.5 Pro (XHigh)"
        )
        XCTAssertEqual(TelemetryCopyFormatter.resolvedDisplayModel(stats: stats), "Orchestrator · 2.5 Pro (XHigh)")
        XCTAssertEqual(
            TelemetryCopyFormatter.modelBadgeTooltip(stats: stats),
            "综合编排模型：Orchestrator · 2.5 Pro (XHigh)\n当前阶段：规划阶段（Gemini 2.5 Pro (XHigh)）"
        )

        stats.activeModel = "Gemini 2.5 Flash (XHigh)"
        stats.orchestrator = OrchestratorSessionInfo(
            phase: .executing,
            primaryModelLabel: "Gemini 2.5 Pro (XHigh)",
            currentStepModelLabel: "Gemini 2.5 Flash (XHigh)"
        )
        XCTAssertEqual(TelemetryCopyFormatter.resolvedDisplayModel(stats: stats), "Orchestrator · 2.5 Pro (XHigh)")
        XCTAssertEqual(
            TelemetryCopyFormatter.modelBadgeTooltip(stats: stats),
            "综合编排模型：Orchestrator · 2.5 Pro (XHigh)\n当前阶段：执行阶段（Gemini 2.5 Flash (XHigh)）\n规划主模型：Gemini 2.5 Pro (XHigh)"
        )
        XCTAssertTrue(
            TelemetryCopyFormatter.formatClipboardSummary(stats: stats).hasPrefix("Orchestrator · 2.5 Pro (XHigh) | ")
        )
    }

    func testOrchestratorWaitFallbackAntiDoublePrefixAndPlainModel() {
        var stats = ConversationStatsSnapshot.empty(conversationId: "orch-2")
        stats.activeModel = "-"
        stats.orchestrator = OrchestratorSessionInfo(phase: .planning, primaryModelLabel: "", currentStepModelLabel: "")
        XCTAssertEqual(
            TelemetryCopyFormatter.resolvedDisplayModel(stats: stats, fallbackModelLabel: "Gemini 2.5 Lite (High)"),
            "Orchestrator · 2.5 Lite (High)"
        )
        XCTAssertEqual(TelemetryCopyFormatter.resolvedDisplayModel(stats: stats), "Orchestrator")
        XCTAssertEqual(
            TelemetryCopyFormatter.modelBadgeTooltip(stats: stats),
            "综合编排模型：Orchestrator\n当前阶段：规划阶段（等待响应）"
        )

        stats.orchestrator = OrchestratorSessionInfo(
            phase: .planning,
            primaryModelLabel: "Orchestrator (Pro)",
            currentStepModelLabel: "Orchestrator (Pro)"
        )
        XCTAssertEqual(TelemetryCopyFormatter.resolvedDisplayModel(stats: stats), "Orchestrator (Pro)")

        stats.orchestrator = nil
        stats.activeModel = "Unknown"
        XCTAssertEqual(
            TelemetryCopyFormatter.resolvedDisplayModel(stats: stats, fallbackModelLabel: "Gemini 2.5 Pro (Med)"),
            "Gemini 2.5 Pro (Med)"
        )
        XCTAssertEqual(
            TelemetryCopyFormatter.modelBadgeTooltip(stats: stats, fallbackModelLabel: "Gemini 2.5 Pro (Med)"),
            "当前活跃模型：Gemini 2.5 Pro (Med)"
        )
    }

    func testQuotaCountdownAndSwiftUIToAppKitCoordinateFlip() {
        let baseNow = Date(timeIntervalSince1970: 1_795_000_000)
        let isoFmt = ISO8601DateFormatter()

        let in39m = isoFmt.string(from: baseNow.addingTimeInterval(39 * 60 + 20))
        XCTAssertEqual(
            TelemetryCopyFormatter.formatQuotaResetCountdown(resetTimeISO: in39m, now: baseNow),
            "39m 后重置"
        )

        let in6d14h = isoFmt.string(from: baseNow.addingTimeInterval((6 * 24 + 14) * 3600 + 120))
        XCTAssertEqual(
            TelemetryCopyFormatter.formatQuotaResetCountdown(resetTimeISO: in6d14h, now: baseNow),
            "6d 14h 后重置"
        )

        let expired = isoFmt.string(from: baseNow.addingTimeInterval(-30))
        XCTAssertEqual(
            TelemetryCopyFormatter.formatQuotaResetCountdown(resetTimeISO: expired, now: baseNow),
            "即将重置"
        )

        // 验证 440×600 包络（含 28pt 阴影出血内边距）内底部 42×42 水滴 SwiftUI Top-Left -> AppKit Bottom-Left 精确一致
        let envSize = DockAnchorCalculator.defaultPanelEnvelopeSize
        let bleed = DockAnchorCalculator.panelShadowBleed
        let dotSize = DockAnchorCalculator.miniDotSize
        let swiftUIDot = CGRect(
            x: envSize.width - bleed - dotSize.width,
            y: envSize.height - bleed - dotSize.height,
            width: dotSize.width,
            height: dotSize.height
        )
        let appKitDot = ScreenCoordinateConverter.swiftUIToAppKitRect(
            swiftUIDot,
            containerHeight: envSize.height
        )
        let solved = DockAnchorCalculator.solvePanelAndAnchorLayout(
            hostFrame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            anchorSize: dotSize,
            anchor: .defaultPosition
        )
        XCTAssertEqual(appKitDot, CGRect(x: 370, y: 28, width: 42, height: 42))
        XCTAssertEqual(appKitDot, solved.anchorFrameInPanel)
    }
}

/// 零分配 ISO 8601 解析与快照展示等价判定单测
final class ISO8601AndSnapshotEqualityTests: XCTestCase {
    func testFastISO8601DateParsingAndSnapshotDisplayEquality() throws {
        let fracRef = ISO8601DateFormatter()
        fracRef.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stdRef = ISO8601DateFormatter()
        stdRef.formatOptions = [.withInternetDateTime]

        let validSamples: [(String, Double)] = [
            ("2026-11-25T08:09:10Z", 1_795_594_150.0),
            ("2026-11-25T08:09:10.123Z", 1_795_594_150.123),
            ("2026-11-25T08:09:10.123456Z", 1_795_594_150.123456),
            ("2026-11-25T16:09:10+08:00", 1_795_594_150.0),
            ("2026-11-25T02:39:10-05:30", 1_795_594_150.0),
            ("2024-02-29T23:59:59Z", 1_709_251_199.0),
        ]
        for (raw, expectedSec) in validSamples {
            let parsed = try XCTUnwrap(TelemetryCopyFormatter.parseISO8601Date(raw), "合法时间解析失败：\(raw)")
            XCTAssertEqual(parsed.timeIntervalSince1970, expectedSec, accuracy: 0.000_001, raw)
            if !raw.contains("123456") {
                let ref = try XCTUnwrap(fracRef.date(from: raw) ?? stdRef.date(from: raw))
                XCTAssertEqual(parsed.timeIntervalSince1970, ref.timeIntervalSince1970, accuracy: 0.000_001, raw)
            }
        }

        XCTAssertNil(TelemetryCopyFormatter.parseISO8601Date("2026-02-32T12:00:00Z"))
        XCTAssertNil(TelemetryCopyFormatter.parseISO8601Date("2026-13-01T00:00:00Z"))
        XCTAssertNil(TelemetryCopyFormatter.parseISO8601Date("invalid-date"))
        XCTAssertNil(TelemetryCopyFormatter.parseISO8601Date(""))

        let snapA = TelemetrySnapshot(
            conversationId: "conv-eq",
            conversationTitle: "标题",
            recentConversations: [],
            stats: .empty(),
            quotas: [QuotaBucket(id: "g", group: "Gemini", window: "5h", remainingPct: 80)],
            timestampMs: 1000
        )
        var snapB = snapA
        snapB.timestampMs = 9999
        XCTAssertTrue(snapA.hasSameDisplayContent(as: snapB))
        snapB.conversationTitle = "新标题"
        XCTAssertFalse(snapA.hasSameDisplayContent(as: snapB))
    }
}
