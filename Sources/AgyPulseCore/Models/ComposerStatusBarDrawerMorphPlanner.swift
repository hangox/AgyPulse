import CoreGraphics
import Foundation

/// 状态条底缘 ⇄ 抽屉上方共享元素映射的主角槽位
public enum DrawerMorphSlot: String, CaseIterable, Hashable, Sendable {
    case activityDot
    case context
    case quota5h
    case quotaWeekly
    case speed
    case session
    case today

    /// 将状态条分段 ID 映射到对应的抽屉主角槽位
    public static func slot(forSegmentID id: String) -> DrawerMorphSlot? {
        switch id {
        case "context":
            return .context
        case "quota_5h":
            return .quota5h
        case "quota_weekly":
            return .quotaWeekly
        case "speed":
            return .speed
        case "session":
            return .session
        case "today":
            return .today
        default:
            return nil
        }
    }
}

/// 单个主角槽位在特定全局进度下的几何、缩放与文案交接输入规格
public struct DrawerMorphFlightRequest: Equatable, Sendable {
    public let slot: DrawerMorphSlot
    public let sourceRect: CGRect
    public let targetRect: CGRect
    public let sourceFontSize: CGFloat
    public let targetFontSize: CGFloat
    public let textsEqual: Bool

    public init(
        slot: DrawerMorphSlot,
        sourceRect: CGRect,
        targetRect: CGRect,
        sourceFontSize: CGFloat,
        targetFontSize: CGFloat,
        textsEqual: Bool
    ) {
        self.slot = slot
        self.sourceRect = sourceRect
        self.targetRect = targetRect
        self.sourceFontSize = sourceFontSize
        self.targetFontSize = targetFontSize
        self.textsEqual = textsEqual
    }
}

/// 单个主角槽位在特定全局进度下的几何、缩放与文案交接采样值
public struct DrawerMorphFlightSample: Equatable, Sendable {
    public let localProgress: CGFloat
    public let center: CGPoint
    public let targetScale: CGFloat
    public let sourceScale: CGFloat
    public let sourceOpacity: Double
    public let targetOpacity: Double

    public init(
        localProgress: CGFloat,
        center: CGPoint,
        targetScale: CGFloat,
        sourceScale: CGFloat,
        sourceOpacity: Double,
        targetOpacity: Double
    ) {
        self.localProgress = localProgress
        self.center = center
        self.targetScale = targetScale
        self.sourceScale = sourceScale
        self.sourceOpacity = sourceOpacity
        self.targetOpacity = targetOpacity
    }
}

/// 抽屉展开/收起全阶段外壳、底缘及各区块的透明度快照
public struct DrawerMorphStageOpacities: Equatable, Sendable {
    public let drawerShellOpacity: Double
    public let collapsedBarOpacity: Double
    public let headerOpacity: Double
    public let contextOpacity: Double
    public let summaryOpacity: Double
    public let diagnosticsOpacity: Double
    public let footerOpacity: Double
    public let isFlightActive: Bool

    public init(
        drawerShellOpacity: Double,
        collapsedBarOpacity: Double,
        headerOpacity: Double,
        contextOpacity: Double,
        summaryOpacity: Double,
        diagnosticsOpacity: Double,
        footerOpacity: Double,
        isFlightActive: Bool
    ) {
        self.drawerShellOpacity = drawerShellOpacity
        self.collapsedBarOpacity = collapsedBarOpacity
        self.headerOpacity = headerOpacity
        self.contextOpacity = contextOpacity
        self.summaryOpacity = summaryOpacity
        self.diagnosticsOpacity = diagnosticsOpacity
        self.footerOpacity = footerOpacity
        self.isFlightActive = isFlightActive
    }
}

/// 状态条 ⇄ 抽屉 120Hz 共享元素飞行映射纯数学规划器（无 UIKit/AppKit 副作用，可全量单测）
public enum ComposerStatusBarDrawerMorphPlanner {
    /// 已整体上移或被抽屉吸收展示的分段 ID（展开态底缘微栏不再重复显示）
    public static let drawerCoveredSegmentIDs: Set<String> = [
        "context",
        "quota_5h",
        "quota_weekly",
        "speed",
        "cache",
        "compact",
        "session",
        "today",
    ]

    /// 各主角槽位的错落起飞/落位相位窗口（反向收起时自然呈镜像对称）
    public static func phaseRange(for slot: DrawerMorphSlot) -> (start: CGFloat, end: CGFloat) {
        switch slot {
        case .activityDot:
            return (0.00, 1.00)
        case .context:
            return (0.00, 0.94)
        case .quota5h:
            return (0.04, 0.96)
        case .quotaWeekly:
            return (0.07, 0.98)
        case .speed:
            return (0.10, 1.00)
        case .session:
            return (0.11, 1.00)
        case .today:
            return (0.12, 1.00)
        }
    }

    /// 求解当前配置与布局下允许参与飞行映射的槽位集合（滚动回退自动关闭，自定义模板或窄窗缺列自动跳过）
    public static func resolvableMorphSlots(
        displayModel: ComposerStatusBarDisplayModel,
        needsScrollFallback: Bool,
        shows5hInSummary: Bool = true,
        showsSessionInSummary: Bool = true,
        showsTodayInSummary: Bool = true
    ) -> Set<DrawerMorphSlot> {
        guard !needsScrollFallback else { return [] }
        var slots: Set<DrawerMorphSlot> = []
        if displayModel.style.showActivityDot {
            slots.insert(.activityDot)
        }
        if let firstRow = displayModel.rows.first {
            for segment in firstRow.leading + firstRow.trailing {
                guard let matched = DrawerMorphSlot.slot(forSegmentID: segment.id) else { continue }
                if matched == .quota5h && !shows5hInSummary { continue }
                if matched == .session && !showsSessionInSummary { continue }
                if matched == .today && !showsTodayInSummary { continue }
                slots.insert(matched)
            }
        }
        return slots
    }

    /// 计算单个槽位在给定全局进度下的精确飞行采样（从大字号向小字号缩放防锯齿）
    public static func flightSample(
        request: DrawerMorphFlightRequest,
        globalProgress: CGFloat
    ) -> DrawerMorphFlightSample {
        let clampedGlobal = clamp01(globalProgress)
        let range = phaseRange(for: request.slot)
        let span = max(0.0001, range.end - range.start)
        let localT = clamp01((clampedGlobal - range.start) / span)

        let center = CGPoint(
            x: lerp(request.sourceRect.midX, request.targetRect.midX, localT),
            y: lerp(request.sourceRect.midY, request.targetRect.midY, localT)
        )
        let safeSourceFont = max(1, request.sourceFontSize)
        let safeTargetFont = max(1, request.targetFontSize)
        let targetScale = lerp(safeSourceFont / safeTargetFont, 1.0, localT)
        let sourceScale = lerp(1.0, safeTargetFont / safeSourceFont, localT)

        let sourceOpacity: Double
        let targetOpacity: Double
        if request.textsEqual {
            sourceOpacity = 0.0
            targetOpacity = 1.0
        } else {
            sourceOpacity = 1.0 - smoothstep(0.0, 0.34, Double(localT))
            targetOpacity = smoothstep(0.08, 0.44, Double(localT))
        }

        return DrawerMorphFlightSample(
            localProgress: localT,
            center: center,
            targetScale: targetScale,
            sourceScale: sourceScale,
            sourceOpacity: sourceOpacity,
            targetOpacity: targetOpacity
        )
    }

    /// 计算全舞台外壳、折叠条与内部区块在特定进度下的透明度快照
    public static func stageOpacities(
        globalProgress: CGFloat,
        isPresented: Bool,
        reduceMotion: Bool,
        renderDrawerShell: Bool
    ) -> DrawerMorphStageOpacities {
        if reduceMotion {
            let shown = isPresented ? 1.0 : 0.0
            return DrawerMorphStageOpacities(
                drawerShellOpacity: shown,
                collapsedBarOpacity: isPresented ? 0.0 : 1.0,
                headerOpacity: shown,
                contextOpacity: shown,
                summaryOpacity: shown,
                diagnosticsOpacity: shown,
                footerOpacity: shown,
                isFlightActive: false
            )
        }

        let p = clamp01(globalProgress)
        let isFlightActive = renderDrawerShell && p > 0.001 && p < 0.999
        let clampedDouble = Double(p)
        return DrawerMorphStageOpacities(
            drawerShellOpacity: smoothstep(0.0, 0.24, clampedDouble),
            collapsedBarOpacity: renderDrawerShell ? (1.0 - smoothstep(0.0, 0.30, clampedDouble)) : 1.0,
            headerOpacity: smoothstep(0.24, 0.72, clampedDouble),
            contextOpacity: smoothstep(0.28, 0.76, clampedDouble),
            summaryOpacity: smoothstep(0.34, 0.84, clampedDouble),
            diagnosticsOpacity: smoothstep(0.42, 0.92, clampedDouble),
            footerOpacity: smoothstep(0.50, 0.94, clampedDouble),
            isFlightActive: isFlightActive
        )
    }

    /// 过滤出未上移至抽屉上方、可在 22pt 收起微栏左侧保留的补充分段（如窄/中窗回退会话或今日总计、自定义段）
    public static func remainingFooterSegments(
        from displayModel: ComposerStatusBarDisplayModel,
        showsSessionInSummary: Bool = false,
        showsTodayInSummary: Bool = true,
        limit: Int = 2
    ) -> [ComposerStatusBarSegment] {
        guard limit > 0, let firstRow = displayModel.rows.first else { return [] }
        var covered = drawerCoveredSegmentIDs
        if !showsSessionInSummary {
            covered.remove("session")
        }
        if !showsTodayInSummary {
            covered.remove("today")
        }
        let candidates = (firstRow.leading + firstRow.trailing).filter {
            !covered.contains($0.id)
        }
        return Array(candidates.prefix(limit))
    }

    private static func clamp01(_ value: CGFloat) -> CGFloat {
        min(1.0, max(0.0, value))
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    private static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let span = max(0.0001, edge1 - edge0)
        let t = min(1.0, max(0.0, (x - edge0) / span))
        return t * t * (3.0 - 2.0 * t)
    }
}
