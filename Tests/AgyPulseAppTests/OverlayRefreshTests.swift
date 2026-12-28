@testable import AgyPulse
import AgyPulseCore
import AppKit
import QuartzCore
import XCTest

@MainActor
final class OverlayRefreshTests: XCTestCase {
    func testAmbientCadencesMeetWithoutChangingTheirIntervals() async {
        let now = Date(timeIntervalSinceReferenceDate: 100.24)
        for rate in [8.0, 12, 16] {
            let interval = 1 / rate
            let first = OverlayRestPolicy.nextFrameDate(interval: interval, now: now)
            XCTAssertEqual(first.timeIntervalSinceReferenceDate, 100.25, accuracy: 0.000001)
            let next = OverlayRestPolicy.nextFrameDate(interval: interval, now: first)
            XCTAssertEqual(next.timeIntervalSince(first), interval, accuracy: 0.000001)
        }
    }

    func testFivePointCoverageSurvivesSharedAncestors() async {
        let zone = CGRect(x: 10, y: 20, width: 905, height: 34)
        XCTAssertEqual(ComposerGeometryProbe.buildPointHitSampleXs(for: zone), [26, 58, 462.5, 867, 899])
        var paths = PopupAncestorPaths<Int>()
        var reads: [Int] = []
        for point in 1...5 {
            XCTAssertTrue(paths.allows(point, limit: 10) { node in
                reads.append(node)
                return node == 7 ? .boundary : .next(node == 6 ? 7 : 6)
            })
        }
        XCTAssertEqual(reads, [1, 6, 7, 2, 3, 4, 5])
    }

    func testScrollContainerRejectsNewDescendantsButNotTheNextQuery() async {
        var paths = PopupAncestorPaths<Int>()
        XCTAssertFalse(paths.allows(1, limit: 10) { $0 == 2 ? .blocked : .next(2) })
        XCTAssertFalse(paths.allows(3, limit: 10) {
            XCTAssertEqual($0, 3)
            return .next(2)
        })
        var next = PopupAncestorPaths<Int>()
        XCTAssertTrue(next.allows(3, limit: 10) { $0 == 2 ? .boundary : .next(2) })
    }

    func testCachedSuffixMustFitRemainingDepth() async {
        var paths = PopupAncestorPaths<Int>()
        XCTAssertFalse(paths.allows(1, limit: 3) { $0 == 3 ? .blocked : .next($0 + 1) })
        XCTAssertTrue(paths.allows(0, limit: 3) { .next($0 + 1) })
        XCTAssertFalse(paths.allows(0, limit: 4) { $0 == 3 ? .blocked : .next($0 + 1) })
    }

    func testMissingAndCyclicPathsAreNotMemoized() async {
        var paths = PopupAncestorPaths<Int>()
        XCTAssertTrue(paths.allows(1, limit: 10) { _ in .next(nil) })
        var reads = 0
        XCTAssertTrue(paths.allows(1, limit: 10) { node in
            reads += 1
            return .next(node)
        })
        XCTAssertEqual(reads, 10)
        XCTAssertFalse(paths.allows(1, limit: 10) { _ in .blocked })
    }

    func testUnavailableComposerCannotRetainRoundNodes() async {
        let probe = ComposerGeometryProbe()
        let previous = probe.roundNodes
        XCTAssertNil(probe.probe(pid: 0, hostWindowID: 0, hostFrameQuartz: .zero))
        XCTAssertFalse(previous === probe.roundNodes)
    }

    func testBatchedControlLabelsPreserveGenerationModelAndContext() async {
        var hints = CodexComposerLiveHints.empty
        let child = AXUIElementCreateApplication(getpid())
        let children = [child] as NSArray
        let button: [AnyObject?] = ["AXButton" as NSString, nil, "停止" as NSString, children]
        XCTAssertEqual(CodexWindowProvider.consumeHintFields(button, into: &hints), [child])
        XCTAssertTrue(hints.isGenerating)
        let model: [AnyObject?] = ["AXMenuButton" as NSString, "GPT-5.2 High" as NSString, nil]
        XCTAssertTrue(CodexWindowProvider.consumeHintFields(model, into: &hints).isEmpty)
        XCTAssertEqual(hints.selectedModelLabel, "GPT-5.2")
        XCTAssertEqual(hints.selectedEffortLabel, "High")
        let usage: [AnyObject?] = ["AXGroup" as NSString, nil, "上下文用量：28%" as NSString]
        _ = CodexWindowProvider.consumeHintFields(usage, into: &hints)
        XCTAssertEqual(hints.contextUsagePercent, 28)
    }

    func testBatchedControlLabelsSkipTextAreaSubtree() async {
        var hints = CodexComposerLiveHints.empty
        let children = [AXUIElementCreateApplication(getpid())] as NSArray
        let fields: [AnyObject?] = ["AXTextArea" as NSString, nil, "停止" as NSString, children]
        XCTAssertTrue(CodexWindowProvider.consumeHintFields(fields, into: &hints).isEmpty)
        XCTAssertTrue(CodexWindowProvider.consumeHintFields([], into: &hints).isEmpty)
        XCTAssertFalse(hints.isGenerating)
        XCTAssertNil(hints.selectedModelLabel)
    }

    func testUnchangedLayerTransformDoesNotWriteAgain() async {
        let layer = CALayer()
        let transform = CATransform3DMakeRotation(0.3, 0, 0, 1)
        let writes = expectation(description: "仅变换值变化时写入")
        writes.expectedFulfillmentCount = 2
        writes.assertForOverFulfill = true
        let token = layer.observe(\.transform, options: [.new]) { _, _ in writes.fulfill() }
        defer { token.invalidate() }
        OverlayLayerUpdates.withoutActions {
            layer.applyTransform(transform)
            layer.applyTransform(transform)
            layer.applyTransform(CATransform3DIdentity)
        }
        await fulfillment(of: [writes], timeout: 0.3)
    }
}
