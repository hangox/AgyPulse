import CoreGraphics
import XCTest
@testable import AgyPulseCore

/// `resolveOrderedHostPairs` 下标安全映射回归单元测试（防止跳过无效前缀窗口后越界或错位）
final class HostWindowOrderedPairsTests: XCTestCase {
    private let hostBounds = CGRect(x: 0, y: 30, width: 2560, height: 1363)

    func testResolveOrderedHostPairsDoesNotCrashWhenSkippedPrefixCreatesSparseIndices() {
        let survivingDesc = HostAXWindowDescriptor(
            index: 1,
            frameQuartz: CGRect(x: 40, y: 40, width: 900, height: 600),
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "Main — Antigravity",
            isFocusedWindow: true,
            isMainWindow: true,
            hasWebArea: true
        )
        let enriched = [survivingDesc.withWebAreaMatch(.primaryHost)]
        let resolved = HostWindowCandidateEvaluator.resolveOrderedHostPairs(
            basePairs: [(element: "win-1", desc: survivingDesc)],
            enriched: enriched
        )

        XCTAssertEqual(resolved.count, 1)
        XCTAssertEqual(resolved.first?.element, "win-1")
        XCTAssertEqual(resolved.first?.desc.webAreaMatch, .primaryHost)
    }

    func testResolveOrderedHostPairsPreservesElementAlignmentAcrossNonContiguousReordering() {
        let secondaryDesc = HostAXWindowDescriptor(
            index: 1,
            frameQuartz: CGRect(x: 40, y: 40, width: 1200, height: 800),
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "Secondary — Antigravity",
            isFocusedWindow: false,
            isMainWindow: false
        )
        let focusedDesc = HostAXWindowDescriptor(
            index: 3,
            frameQuartz: CGRect(x: 80, y: 60, width: 1400, height: 900),
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "Focused — Antigravity",
            isFocusedWindow: true,
            isMainWindow: true
        )
        let resolved = HostWindowCandidateEvaluator.resolveOrderedHostPairs(
            basePairs: [
                (element: "win-secondary", desc: secondaryDesc),
                (element: "win-focused", desc: focusedDesc),
            ],
            enriched: [
                secondaryDesc.withWebAreaMatch(.primaryHost),
                focusedDesc.withWebAreaMatch(.primaryHost),
            ]
        )

        XCTAssertEqual(resolved.map(\.element), ["win-focused", "win-secondary"])
        XCTAssertEqual(resolved.map(\.desc.index), [3, 1])
    }

    func testResolveOrderedHostPairsIgnoresOrphanEnrichedIndexSafely() {
        let validDesc = HostAXWindowDescriptor(
            index: 2,
            frameQuartz: hostBounds,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "Valid — Antigravity",
            isFocusedWindow: true
        )
        let orphanDesc = HostAXWindowDescriptor(
            index: 99,
            frameQuartz: hostBounds,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "Orphan — Antigravity",
            isFocusedWindow: true
        )
        let resolved = HostWindowCandidateEvaluator.resolveOrderedHostPairs(
            basePairs: [(element: "win-2", desc: validDesc)],
            enriched: [
                orphanDesc.withWebAreaMatch(.primaryHost),
                validDesc.withWebAreaMatch(.primaryHost),
            ]
        )

        XCTAssertEqual(resolved.count, 1)
        XCTAssertEqual(resolved.first?.element, "win-2")
        XCTAssertEqual(resolved.first?.desc.index, 2)
    }
}
