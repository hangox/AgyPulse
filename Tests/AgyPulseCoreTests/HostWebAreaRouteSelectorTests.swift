import CoreGraphics
import XCTest
@testable import AgyPulseCore

/// 验证多 AXWebArea 场景下真实 Antigravity 主宿主识别与路由信号择优逻辑
final class HostWebAreaRouteSelectorTests: XCTestCase {
    private let fullWindowFrame = CGRect(x: 0, y: 30, width: 2560, height: 1410)
    private let subpanelFrame = CGRect(x: 1155, y: 118, width: 1396, height: 1313)
    private let convId = "11111111-2222-3333-4444-555555555555"

    func testEmbeddedLocalhostRootDoesNotHijackConversationRoute() {
        let embeddedPreview = HostWebAreaRouteCandidate(
            url: "http://localhost:7860/",
            title: "Local Preview App",
            frameQuartz: subpanelFrame,
            hasChildren: true
        )
        let mainHost = HostWebAreaRouteCandidate(
            url: "http://127.0.0.1:64466/c/\(convId)?project=demo-proj&tab=file__demo",
            title: "Demo Task - demo-proj - Antigravity",
            frameQuartz: fullWindowFrame,
            hasChildren: true
        )

        let selected = HostWebAreaRouteSelector.selectBestRouteSignal(
            from: [embeddedPreview, mainHost],
            windowFrameQuartz: fullWindowFrame,
            windowTitle: "Demo Task - demo-proj - Antig..."
        )
        XCTAssertEqual(selected, .conversation(id: convId))
    }

    func testRealBlankNewSessionPreferredOverEmbeddedLocalhost() {
        let embeddedPreview = HostWebAreaRouteCandidate(
            url: "http://localhost:7860/",
            title: "Local Preview App",
            frameQuartz: subpanelFrame,
            hasChildren: true
        )
        let mainBlankHost = HostWebAreaRouteCandidate(
            url: "http://127.0.0.1:64466/?project=demo-proj",
            title: "Antigravity",
            frameQuartz: fullWindowFrame,
            hasChildren: true
        )

        let selected = HostWebAreaRouteSelector.selectBestRouteSignal(
            from: [embeddedPreview, mainBlankHost],
            windowFrameQuartz: fullWindowFrame,
            windowTitle: "Antigravity"
        )
        XCTAssertEqual(selected, .blankNewConversation)
    }

    func testMainBlankHostPreferredOverEmbeddedSubpanelConversationPath() {
        let embeddedWithConvPath = HostWebAreaRouteCandidate(
            url: "http://localhost:3000/c/deadbeef",
            title: "Embedded Docs",
            frameQuartz: subpanelFrame,
            hasChildren: true
        )
        let mainBlankHost = HostWebAreaRouteCandidate(
            url: "http://127.0.0.1:64466/",
            title: "demo-proj - Antigravity",
            frameQuartz: fullWindowFrame,
            hasChildren: true
        )

        let selected = HostWebAreaRouteSelector.selectBestRouteSignal(
            from: [embeddedWithConvPath, mainBlankHost],
            windowFrameQuartz: fullWindowFrame,
            windowTitle: "demo-proj - Antigravity"
        )
        XCTAssertEqual(selected, .blankNewConversation)
    }

    func testEmbeddedSubpanelRootOnlyReturnsNil() {
        let embeddedOnly = HostWebAreaRouteCandidate(
            url: "http://localhost:7860/",
            title: "Local Preview App",
            frameQuartz: subpanelFrame,
            hasChildren: true
        )

        let selected = HostWebAreaRouteSelector.selectBestRouteSignal(
            from: [embeddedOnly],
            windowFrameQuartz: fullWindowFrame,
            windowTitle: "Demo Task - demo-proj - Antigravity"
        )
        XCTAssertNil(selected)
    }

    func testMissingMetadataFallsBackToConversationOverBlankRoot() {
        let blankRoot = HostWebAreaRouteCandidate(
            url: "http://localhost:7860/",
            title: nil,
            frameQuartz: nil,
            hasChildren: true
        )
        let conversationCandidate = HostWebAreaRouteCandidate(
            url: "http://127.0.0.1:64466/c/\(convId)",
            title: nil,
            frameQuartz: nil,
            hasChildren: true
        )

        let selected = HostWebAreaRouteSelector.selectBestRouteSignal(
            from: [blankRoot, conversationCandidate],
            windowFrameQuartz: nil,
            windowTitle: nil
        )
        XCTAssertEqual(selected, .conversation(id: convId))
    }

    func testOrderedPrimaryHostIndicesPlacesMainHostFirst() {
        let embeddedPreview = HostWebAreaRouteCandidate(
            url: "http://localhost:7860/",
            title: "Local Preview App",
            frameQuartz: subpanelFrame,
            hasChildren: true
        )
        let emptyHost = HostWebAreaRouteCandidate(
            url: "http://127.0.0.1:64466/",
            title: nil,
            frameQuartz: fullWindowFrame,
            hasChildren: false
        )
        let mainHost = HostWebAreaRouteCandidate(
            url: "http://127.0.0.1:64466/c/\(convId)?project=demo-proj",
            title: "Demo Task - demo-proj - Antigravity",
            frameQuartz: fullWindowFrame,
            hasChildren: true
        )

        let indices = HostWebAreaRouteSelector.orderedPrimaryHostIndices(
            from: [embeddedPreview, emptyHost, mainHost],
            windowFrameQuartz: fullWindowFrame,
            windowTitle: "Demo Task - demo-proj - Antig..."
        )
        XCTAssertEqual(indices.first, 2)
        XCTAssertEqual(indices.last, 0)
    }

    func testSubpanelShortTitlePrefixDoesNotEscapeFilter() {
        let embeddedGradio = HostWebAreaRouteCandidate(
            url: "http://localhost:7860/",
            title: "Gradio",
            frameQuartz: subpanelFrame,
            hasChildren: true
        )

        let selected = HostWebAreaRouteSelector.selectBestRouteSignal(
            from: [embeddedGradio],
            windowFrameQuartz: fullWindowFrame,
            windowTitle: "Gradio Demo - myproj - Antigravity"
        )
        XCTAssertNil(selected)
    }

    func testAreaComparisonPreservesStrictWeakOrderingAcrossAllPermutations() {
        let candA = HostWebAreaRouteCandidate(
            url: "http://127.0.0.1:64466/a",
            title: nil,
            frameQuartz: CGRect(x: 0, y: 0, width: 100.0, height: 10.0),
            hasChildren: true
        )
        let candB = HostWebAreaRouteCandidate(
            url: "http://localhost:7860/b",
            title: nil,
            frameQuartz: CGRect(x: 0, y: 0, width: 100.08, height: 10.0),
            hasChildren: true
        )
        let candC = HostWebAreaRouteCandidate(
            url: "http://localhost:7860/c",
            title: nil,
            frameQuartz: CGRect(x: 0, y: 0, width: 100.16, height: 10.0),
            hasChildren: true
        )
        let items: [(label: String, candidate: HostWebAreaRouteCandidate)] = [
            ("A", candA),
            ("B", candB),
            ("C", candC),
        ]
        let permutations: [[Int]] = [
            [0, 1, 2], [0, 2, 1],
            [1, 0, 2], [1, 2, 0],
            [2, 0, 1], [2, 1, 0],
        ]

        for perm in permutations {
            let candidates = perm.map { items[$0].candidate }
            let orderedIndices = HostWebAreaRouteSelector.orderedPrimaryHostIndices(
                from: candidates,
                windowFrameQuartz: fullWindowFrame,
                windowTitle: "Demo"
            )
            let orderedLabels = orderedIndices.map { items[perm[$0]].label }
            // 量化面积分别为 1000 / 1001 / 1002，任意排列下均须严格产出 ["C", "B", "A"]
            XCTAssertEqual(orderedLabels, ["C", "B", "A"], "排列 \(perm) 破坏严格弱序")
        }
    }

    func testNonFiniteOrOverflowAreaDoesNotTrap() {
        let infiniteCand = HostWebAreaRouteCandidate(
            url: "http://127.0.0.1:64466/c/\(convId)",
            title: nil,
            frameQuartz: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 100),
            hasChildren: true
        )
        let hugeCand = HostWebAreaRouteCandidate(
            url: "http://localhost:7860/",
            title: nil,
            frameQuartz: CGRect(x: 0, y: 0, width: 1e12, height: 1e12),
            hasChildren: true
        )
        let selected = HostWebAreaRouteSelector.selectBestRouteSignal(
            from: [infiniteCand, hugeCand],
            windowFrameQuartz: nil,
            windowTitle: "Demo"
        )
        XCTAssertEqual(selected, .conversation(id: convId))
    }
}
