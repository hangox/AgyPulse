import AgyPulseCore
import CoreGraphics
import Testing

@Suite("DropletTaskHintLayoutPlannerTests")
struct DropletTaskHintLayoutPlannerTests {
    @Test("宽屏且右侧留白充裕时锁定 360pt 档位并采用单行顶栏")
    func wideScreenKeepsDefaultFullCard() {
        let host = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let composer = CGRect(x: 484, y: 40, width: 760, height: 96)
        let anchor = CGRect(x: 1666, y: 20, width: 42, height: 42)

        let spec = DropletTaskHintLayoutPlanner.plan(
            hostFrame: host,
            composerFrame: composer,
            anchorFrame: anchor,
            expandDirection: .topLeft
        )

        #expect(spec.cardWidth == 360)
        #expect(spec.compactHeader == false)
        #expect(spec.stackedHeader == false)
        #expect(spec.narrativeLineLimit == 3)
        #expect(spec.timelineBodyLineLimit == 2)
        #expect(spec.qaLineLimit == 1)
        #expect(spec.headerAndFooterLineLimit == 1)
        #expect(spec.mayOverlapContent == false)
    }

    @Test("中等窗口右侧留白 288pt 时匹配 260pt 离散档位且不触发眉栏折行")
    func mediumScreenMatches260TierWithSingleRowHeader() {
        let host = CGRect(x: 0, y: 0, width: 1320, height: 900)
        // 右侧留白：anchor.maxX (1300) - composer.maxX (1000) - 12 = 288pt -> 匹配 <=288 最大档 260pt
        let composer = CGRect(x: 240, y: 40, width: 760, height: 96)
        let anchor = CGRect(x: 1258, y: 20, width: 42, height: 42)

        let spec = DropletTaskHintLayoutPlanner.plan(
            hostFrame: host,
            composerFrame: composer,
            anchorFrame: anchor,
            expandDirection: .topLeft
        )

        #expect(spec.cardWidth == 260)
        #expect(spec.compactHeader == true)
        #expect(spec.stackedHeader == false)
        #expect(spec.narrativeLineLimit == 5)
        #expect(spec.timelineBodyLineLimit == 3)
        #expect(spec.qaLineLimit == 2)
        #expect(spec.headerAndFooterLineLimit == 1)
        #expect(spec.mayOverlapContent == false)
    }

    @Test("偏窄留白 228pt 时匹配 220pt 档位并开启独立眉栏、6 行叙事与 2 行底部指标")
    func narrowButFittableGutterMatches220TierAndStacksHeader() {
        let host = CGRect(x: 0, y: 0, width: 1220, height: 860)
        // 右侧留白：anchor.maxX (1200) - composer.maxX (960) - 12 = 228pt -> 匹配 <=228 最大档 220pt
        let composer = CGRect(x: 200, y: 40, width: 760, height: 96)
        let anchor = CGRect(x: 1158, y: 20, width: 42, height: 42)

        let spec = DropletTaskHintLayoutPlanner.plan(
            hostFrame: host,
            composerFrame: composer,
            anchorFrame: anchor,
            expandDirection: .topLeft
        )

        #expect(spec.cardWidth == 220)
        #expect(spec.compactHeader == true)
        #expect(spec.stackedHeader == true)
        #expect(spec.narrativeLineLimit == 6)
        #expect(spec.timelineBodyLineLimit == 4)
        #expect(spec.qaLineLimit == 2)
        #expect(spec.headerAndFooterLineLimit == 2)
        #expect(spec.mayOverlapContent == false)
    }

    @Test("极窄屏留白低于 180pt 时锁定保底宽 180pt、开启独立眉栏并增高至 7 行")
    func veryNarrowScreenClampsToMinTierAndExpandsToSevenLines() {
        let host = CGRect(x: 0, y: 0, width: 1024, height: 820)
        // 右侧留白：anchor.maxX (1004) - composer.maxX (880) - 12 = 112pt < 180pt
        let composer = CGRect(x: 120, y: 40, width: 760, height: 96)
        let anchor = CGRect(x: 962, y: 20, width: 42, height: 42)

        let spec = DropletTaskHintLayoutPlanner.plan(
            hostFrame: host,
            composerFrame: composer,
            anchorFrame: anchor,
            expandDirection: .topLeft
        )

        #expect(spec.cardWidth == 180)
        #expect(spec.compactHeader == true)
        #expect(spec.stackedHeader == true)
        #expect(spec.narrativeLineLimit == 7)
        #expect(spec.timelineBodyLineLimit == 5)
        #expect(spec.qaLineLimit == 2)
        #expect(spec.headerAndFooterLineLimit == 2)
        #expect(spec.mayOverlapContent == true)
    }

    @Test("水滴停靠在左侧且向右展开时按左侧留白匹配离散档位")
    func leftAnchoredDropletUsesLeftGutter() {
        let host = CGRect(x: 0, y: 0, width: 1360, height: 900)
        // 左侧留白：composer.minX (340) - anchor.minX (20) - 12 = 308pt -> 匹配 300pt 档位
        let composer = CGRect(x: 340, y: 40, width: 760, height: 96)
        let anchor = CGRect(x: 20, y: 20, width: 42, height: 42)

        let spec = DropletTaskHintLayoutPlanner.plan(
            hostFrame: host,
            composerFrame: composer,
            anchorFrame: anchor,
            expandDirection: .topRight
        )

        #expect(spec.cardWidth == 300)
        #expect(spec.compactHeader == false)
        #expect(spec.stackedHeader == false)
        #expect(spec.narrativeLineLimit == 4)
        #expect(spec.mayOverlapContent == false)
    }

    @Test("未探测到输入框时按宿主窗口宽度平滑兜底")
    func fallbackWithoutComposerFrameUsesHostWidth() {
        let narrowHost = CGRect(x: 0, y: 0, width: 980, height: 760)
        let narrowSpec = DropletTaskHintLayoutPlanner.plan(
            hostFrame: narrowHost,
            composerFrame: nil,
            anchorFrame: nil,
            expandDirection: .topLeft
        )
        #expect(narrowSpec.cardWidth == DropletTaskHintLayoutPlanner.minCardWidth)
        #expect(narrowSpec.stackedHeader == true)
        #expect(narrowSpec.narrativeLineLimit == DropletTaskHintLayoutPlanner.maxNarrativeLineLimit)
        #expect(narrowSpec.mayOverlapContent == true)

        let wideHost = CGRect(x: 0, y: 0, width: 1680, height: 1000)
        let wideSpec = DropletTaskHintLayoutPlanner.plan(
            hostFrame: wideHost,
            composerFrame: nil,
            anchorFrame: nil,
            expandDirection: .topLeft
        )
        #expect(wideSpec.cardWidth == 360)
        #expect(wideSpec.compactHeader == false)
        #expect(wideSpec.stackedHeader == false)
        #expect(wideSpec.narrativeLineLimit == 3)
        #expect(wideSpec.mayOverlapContent == false)
    }

    @Test("冷启动缺失全部几何信息时保持默认 360pt 完整卡片")
    func coldStartWithoutGeometryUsesDefaultFull() {
        let spec = DropletTaskHintLayoutPlanner.plan(
            hostFrame: nil,
            composerFrame: nil,
            anchorFrame: nil,
            expandDirection: .topLeft
        )

        #expect(spec == .defaultFull)
    }
}
