import XCTest
@testable import AgyPulseCore

/// 时间轴单步缓存列与副行 Tooltip 预计算单元测试
final class TimelineStepCacheDisplayTests: XCTestCase {
    func testStepCacheDisplayCoversHealthyWarningCriticalAndZeroContext() {
        let healthy = makeCacheStep(idx: 10, input: 1_400, cached: 98_600)
        let warning = makeCacheStep(idx: 20, input: 35_000, cached: 65_000)
        let critical = makeCacheStep(idx: 30, input: 91_500, cached: 8_500)
        let miss = makeCacheStep(idx: 40, input: 50_000, cached: 0)
        let zeroCtx = makeCacheStep(idx: 50, input: 0, cached: 0)

        let healthyItem = TimelineRenderItem.build(step: healthy, showModelTag: true, allModelsUsed: ["Gemini 4 Pro"])
        XCTAssertEqual(healthyItem.shortDurationText, "7.3s")
        XCTAssertEqual(healthyItem.stepCache?.tone, .healthy)
        XCTAssertEqual(healthyItem.stepCache?.label, "缓 98.6%")
        XCTAssertTrue(healthyItem.stepCache?.tooltip.contains("本步缓存 98.6%") == true)
        XCTAssertTrue(healthyItem.subMetadataTooltip?.contains("首字 3.8s") == true)

        let warningItem = TimelineRenderItem.build(step: warning, showModelTag: true, allModelsUsed: ["Gemini 4 Pro"])
        XCTAssertEqual(warningItem.stepCache?.tone, .warning)
        XCTAssertEqual(warningItem.stepCache?.label, "缓 65.0%")

        let criticalItem = TimelineRenderItem.build(step: critical, showModelTag: true, allModelsUsed: ["Gemini 4 Pro"])
        XCTAssertEqual(criticalItem.stepCache?.tone, .critical)
        XCTAssertEqual(criticalItem.stepCache?.label, "缓 8.5%")

        let missItem = TimelineRenderItem.build(step: miss, showModelTag: true, allModelsUsed: ["Gemini 4 Pro"])
        XCTAssertEqual(missItem.stepCache?.tone, .critical)
        XCTAssertEqual(missItem.stepCache?.label, "缓 0%")

        let zeroItem = TimelineRenderItem.build(step: zeroCtx, showModelTag: true, allModelsUsed: ["Gemini 4 Pro"])
        XCTAssertNil(zeroItem.stepCache)

        let userItem = TimelineRenderItem.build(userInput: UserInputEntry(
            idx: 60, timestampSec: 0, previewText: "hi", fullText: "hi", attachmentCount: 0, isManualCompact: false
        ))
        XCTAssertNil(userItem.stepCache)
    }

    private func makeCacheStep(idx: Int, input: Int, cached: Int) -> StepMetrics {
        StepMetrics(
            idx: idx, modelId: 1, modelLabel: "Gemini 4 Pro",
            ttftSec: 3.8, streamSec: 3.5, totalSec: 7.3,
            inputTokens: input, cachedTokens: cached, contextTokens: input + cached,
            thinkingTokens: 100, candidateTokens: 300, outputTokens: 400,
            streamTps: 200.0, e2eTps: 133.3, displayTps: 200.0,
            isOneShot: false, actions: [], thinkingPreview: ""
        )
    }
}
