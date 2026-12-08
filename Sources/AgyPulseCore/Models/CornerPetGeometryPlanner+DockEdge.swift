import CoreGraphics
import Foundation

public extension CornerPetGeometryPlanner {
    /// 左下角 `Settings` 栏顶边线相对宿主底边的高度偏移（pt）
    static let bottomLeftSettingsLedgeHeightPt: CGFloat = 46.0
    /// 四级自动选边退出迟滞系数（当前命中边阈值乘以 0.80 防止临界抖动）
    static let autoDockHysteresisMultiplier: CGFloat = 0.80

    /// 计算左右侧边唯一垂直运动轨道（左侧底限 64pt 避开 Settings 按钮，右侧底限 48pt）
    static func sideEdgeVerticalTrack(
        hostFrameCocoa: CGRect,
        edge: CornerPetResolvedDockEdge
    ) -> CornerPetSideEdgeVerticalTrack {
        let topLimitY = hostFrameCocoa.maxY - 56.0
        let bottomInset: CGFloat = edge == .leftEdge ? 64.0 : 48.0
        let bottomLimitY = min(topLimitY, hostFrameCocoa.minY + bottomInset)
        return CornerPetSideEdgeVerticalTrack(bottomLimitY: bottomLimitY, topLimitY: topLimitY)
    }

    /// 判断宿主窗口顶沿上方是否有足够空间放置顶沿趴姿萌宠
    static func isTopEdgeAvailable(
        hostFrameCocoa: CGRect,
        baseHeightPt: CGFloat,
        visibleScreenFrame: CGRect?,
        thresholdMultiplier: CGFloat = 1.0
    ) -> Bool {
        guard let screen = visibleScreenFrame, !screen.isEmpty else {
            return true
        }
        let topMargin = screen.maxY - hostFrameCocoa.maxY
        return topMargin >= max(40.0, baseHeightPt * 0.52) * thresholdMultiplier
    }

    /// 判断宿主窗口右外侧是否有足够单屏余量放置头朝右探出窗外的萌宠
    static func isRightOuterEdgeAvailable(
        hostFrameCocoa: CGRect,
        baseHeightPt: CGFloat,
        visibleScreenFrame: CGRect?,
        thresholdMultiplier: CGFloat = 1.0
    ) -> Bool {
        guard let screen = visibleScreenFrame, !screen.isEmpty else {
            return false
        }
        let rightMargin = screen.maxX - hostFrameCocoa.maxX
        return rightMargin >= max(52.0, baseHeightPt * 0.62) * thresholdMultiplier
    }

    /// 判断宿主窗口左外侧是否有足够单屏余量放置头朝左探出窗外的萌宠
    static func isLeftOuterEdgeAvailable(
        hostFrameCocoa: CGRect,
        baseHeightPt: CGFloat,
        visibleScreenFrame: CGRect?,
        thresholdMultiplier: CGFloat = 1.0
    ) -> Bool {
        guard let screen = visibleScreenFrame, !screen.isEmpty else {
            return false
        }
        let leftMargin = hostFrameCocoa.minX - screen.minX
        return leftMargin >= max(52.0, baseHeightPt * 0.62) * thresholdMultiplier
    }

    /// 四级自动选边（顶沿 → 右外侧 → 左外侧 → 左下角）并应用 0.80 迟滞缓冲
    static func resolveDockEdge(
        hostFrameCocoa: CGRect,
        baseHeightPt: CGFloat,
        dockPosition: CornerPetDockPosition,
        visibleScreenFrame: CGRect?,
        previousResolvedEdge: CornerPetResolvedDockEdge? = nil
    ) -> CornerPetResolvedDockEdge {
        if dockPosition == .bottomLeft {
            return .bottomLeft
        }
        let topMult = previousResolvedEdge == .topRight ? autoDockHysteresisMultiplier : 1.0
        if isTopEdgeAvailable(
            hostFrameCocoa: hostFrameCocoa,
            baseHeightPt: baseHeightPt,
            visibleScreenFrame: visibleScreenFrame,
            thresholdMultiplier: topMult
        ) {
            return .topRight
        }
        let rightMult = previousResolvedEdge == .rightEdge ? autoDockHysteresisMultiplier : 1.0
        if isRightOuterEdgeAvailable(
            hostFrameCocoa: hostFrameCocoa,
            baseHeightPt: baseHeightPt,
            visibleScreenFrame: visibleScreenFrame,
            thresholdMultiplier: rightMult
        ) {
            return .rightEdge
        }
        let leftMult = previousResolvedEdge == .leftEdge ? autoDockHysteresisMultiplier : 1.0
        if isLeftOuterEdgeAvailable(
            hostFrameCocoa: hostFrameCocoa,
            baseHeightPt: baseHeightPt,
            visibleScreenFrame: visibleScreenFrame,
            thresholdMultiplier: leftMult
        ) {
            return .leftEdge
        }
        return .bottomLeft
    }

    /// 根据宿主窗口 Frame、缩放、停靠选项及屏幕可见区域，求解四级自动外侧探头或左下角恒定包络矩形
    static func solveLayout(
        hostFrameCocoa: CGRect,
        spec: CornerPetRigSpec,
        scale: Double,
        dockOptions: CornerPetDockLayoutOptions,
        visibleScreenFrame: CGRect?,
        previousResolvedEdge: CornerPetResolvedDockEdge? = nil
    ) -> CornerPetSolvedLayout {
        let clampedScale = CGFloat(CornerPetPreferences.clampScale(scale))
        let baseSize = CGSize(
            width: max(48, (CGFloat(spec.baseWidthPt) * clampedScale).rounded()),
            height: max(32, (CGFloat(spec.baseHeightPt) * clampedScale).rounded())
        )
        // 使用未钳位的顶沿指标，避免宿主贴顶时 topLayout.ledgeLocalY 被钳位污染侧边基准线
        let metrics = computeTopLayoutMetrics(
            hostFrameCocoa: hostFrameCocoa,
            spec: spec,
            baseSize: baseSize,
            insetPt: CGFloat(spec.rightEdgeInsetPt) * clampedScale
        )
        let resolvedEdge = resolveDockEdge(
            hostFrameCocoa: hostFrameCocoa,
            baseHeightPt: baseSize.height,
            dockPosition: dockOptions.dockPosition,
            visibleScreenFrame: visibleScreenFrame,
            previousResolvedEdge: previousResolvedEdge
        )
        let hotzone = cornerControlsHotzone(for: hostFrameCocoa)
        switch resolvedEdge {
        case .topRight:
            return solveLayout(
                hostFrameCocoa: hostFrameCocoa,
                spec: spec,
                scale: scale,
                visibleScreenFrame: visibleScreenFrame
            )
        case .bottomLeft:
            return solveBottomLeftLayout(BottomLeftLayoutRequest(
                hostFrameCocoa: hostFrameCocoa,
                baseSize: baseSize,
                metrics: metrics,
                hotzone: hotzone,
                visibleScreenFrame: visibleScreenFrame
            ))
        case .leftEdge, .rightEdge:
            return solveSideEdgeLayout(SideEdgeLayoutRequest(
                hostFrameCocoa: hostFrameCocoa,
                spec: spec,
                baseSize: baseSize,
                scale: scale,
                metrics: metrics,
                hotzone: hotzone,
                dockOptions: dockOptions,
                resolvedEdge: resolvedEdge,
                visibleScreenFrame: visibleScreenFrame
            ))
        }
    }

    /// 将 Cocoa 全局鼠标坐标逆旋转或逆镜像映射到未旋转舞台局部顶左上归一化坐标
    static func normalizedPointInStage(
        screenPointCocoa: CGPoint,
        petFrameCocoa: CGRect,
        resolvedEdge: CornerPetResolvedDockEdge,
        usesDedicatedSidePeek: Bool = false
    ) -> CGPoint? {
        guard petFrameCocoa.width > 1, petFrameCocoa.height > 1 else {
            return nil
        }
        let px = (screenPointCocoa.x - petFrameCocoa.minX) / petFrameCocoa.width
        let py = (petFrameCocoa.maxY - screenPointCocoa.y) / petFrameCocoa.height
        if usesDedicatedSidePeek {
            // 右外侧对原生侧向正立图做水平镜像，故由右侧反转 X；左外侧直接朝左正立无需反转
            return resolvedEdge == .rightEdge ? CGPoint(x: 1.0 - px, y: py) : CGPoint(x: px, y: py)
        }
        switch resolvedEdge {
        case .topRight, .bottomLeft:
            return CGPoint(x: px, y: py)
        case .rightEdge:
            // flipped 舞台顺时针旋转 +π/2 后头朝右，逆映射回未旋转舞台坐标系
            return CGPoint(x: py, y: 1.0 - px)
        case .leftEdge:
            // flipped 舞台逆时针旋转 -π/2 后头朝左，逆映射回未旋转舞台坐标系
            return CGPoint(x: 1.0 - py, y: px)
        }
    }

    /// 将 Cocoa 全局鼠标坐标精确映射至当前精灵画框局部顶左上归一化坐标
    static func normalizedPointInSprite(
        screenPointCocoa: CGPoint,
        petFrameCocoa: CGRect,
        resolvedEdge: CornerPetResolvedDockEdge,
        spriteFrameInStage: CGRect,
        unrotatedStageSize: CGSize,
        usesDedicatedSidePeek: Bool = false
    ) -> CGPoint? {
        guard let stageNorm = normalizedPointInStage(
            screenPointCocoa: screenPointCocoa,
            petFrameCocoa: petFrameCocoa,
            resolvedEdge: resolvedEdge,
            usesDedicatedSidePeek: usesDedicatedSidePeek
        ) else {
            return nil
        }
        guard unrotatedStageSize.width > 1,
              unrotatedStageSize.height > 1,
              spriteFrameInStage.width > 1,
              spriteFrameInStage.height > 1 else {
            return stageNorm
        }
        let stageX = stageNorm.x * unrotatedStageSize.width
        let stageY = stageNorm.y * unrotatedStageSize.height
        return CGPoint(
            x: (stageX - spriteFrameInStage.minX) / spriteFrameInStage.width,
            y: (stageY - spriteFrameInStage.minY) / spriteFrameInStage.height
        )
    }

    private struct BottomLeftLayoutRequest {
        let hostFrameCocoa: CGRect
        let baseSize: CGSize
        let metrics: TopLayoutMetrics
        let hotzone: CGRect
        let visibleScreenFrame: CGRect?
    }

    private struct SideEdgeLayoutRequest {
        let hostFrameCocoa: CGRect
        let spec: CornerPetRigSpec
        let baseSize: CGSize
        let scale: Double
        let metrics: TopLayoutMetrics
        let hotzone: CGRect
        let dockOptions: CornerPetDockLayoutOptions
        let resolvedEdge: CornerPetResolvedDockEdge
        let visibleScreenFrame: CGRect?
    }

    private struct RotatedSideLayoutRequest {
        let hostFrameCocoa: CGRect
        let baseSize: CGSize
        let metrics: TopLayoutMetrics
        let hotzone: CGRect
        let dockOptions: CornerPetDockLayoutOptions
        let resolvedEdge: CornerPetResolvedDockEdge
        let visibleScreenFrame: CGRect?
    }

    private struct DedicatedSideLayoutRequest {
        let hostFrameCocoa: CGRect
        let sideSpec: CornerPetSidePeekSpec
        let scale: Double
        let hotzone: CGRect
        let dockOptions: CornerPetDockLayoutOptions
        let resolvedEdge: CornerPetResolvedDockEdge
        let visibleScreenFrame: CGRect?
    }

    private static func solveSideEdgeLayout(_ req: SideEdgeLayoutRequest) -> CornerPetSolvedLayout {
        if let sideSpec = req.spec.sidePeek {
            return solveDedicatedSidePeekLayout(DedicatedSideLayoutRequest(
                hostFrameCocoa: req.hostFrameCocoa,
                sideSpec: sideSpec,
                scale: req.scale,
                hotzone: req.hotzone,
                dockOptions: req.dockOptions,
                resolvedEdge: req.resolvedEdge,
                visibleScreenFrame: req.visibleScreenFrame
            ))
        }
        return solveRotatedSideEdgeLayout(RotatedSideLayoutRequest(
            hostFrameCocoa: req.hostFrameCocoa,
            baseSize: req.baseSize,
            metrics: req.metrics,
            hotzone: req.hotzone,
            dockOptions: req.dockOptions,
            resolvedEdge: req.resolvedEdge,
            visibleScreenFrame: req.visibleScreenFrame
        ))
    }

    private static func solveBottomLeftLayout(_ req: BottomLeftLayoutRequest) -> CornerPetSolvedLayout {
        let hostFrameCocoa = req.hostFrameCocoa
        let metrics = req.metrics
        let settingsLedgeY = hostFrameCocoa.minY + bottomLeftSettingsLedgeHeightPt
        let rawOriginY = settingsLedgeY - metrics.pawDistanceFromBottom
        let centerX = hostFrameCocoa.minX + min(124.0, max(req.baseSize.width * 0.5 + 12.0, hostFrameCocoa.width * 0.12))
        let rawOriginX = centerX - metrics.stageWidth * 0.5
        let stageSize = CGSize(width: metrics.stageWidth, height: metrics.stageHeight)
        let clamped = clampOriginToVisibleScreen(
            originX: rawOriginX,
            originY: rawOriginY,
            stageSize: stageSize,
            topTransparentReserve: metrics.topTransparentReserve,
            visibleScreenFrame: req.visibleScreenFrame
        )
        let upDeltaY = max(0, clamped.y - rawOriginY)
        let finalLedgeLocalY = upDeltaY > 0.25
            ? min(stageSize.height - 8.0, metrics.ledgeLocalY + upDeltaY)
            : metrics.ledgeLocalY
        let petFrame = CGRect(x: clamped.x.rounded(), y: clamped.y.rounded(), width: stageSize.width, height: stageSize.height)
        return CornerPetSolvedLayout(
            petFrameCocoa: petFrame,
            cornerControlsHotzoneCocoa: req.hotzone,
            baseStageSize: req.baseSize,
            ledgeLineLocalY: finalLedgeLocalY,
            resolvedEdge: .bottomLeft
        )
    }

    private static func solveDedicatedSidePeekLayout(_ req: DedicatedSideLayoutRequest) -> CornerPetSolvedLayout {
        let cal = CornerPetEdgeCalibration.goldenDefault
        let clampedScale = CGFloat(CornerPetPreferences.clampScale(req.scale)) * CGFloat(cal.sideScaleMultiplier)
        let panelW = max(64, (CGFloat(req.sideSpec.baseWidthPt) * clampedScale).rounded())
        let panelH = max(64, (CGFloat(req.sideSpec.baseHeightPt) * clampedScale).rounded())
        let isRight = req.resolvedEdge == .rightEdge
        // 外侧水平原点：右外侧紧贴 host.maxX 向右探出（镜像后墙线在局部左侧 0），左外侧紧贴 host.minX - panelW 向左探出
        let rawX: CGFloat = isRight ? req.hostFrameCocoa.maxX : req.hostFrameCocoa.minX - panelW
        let wallLineLocalX: CGFloat = isRight ? 0 : panelW

        let track = sideEdgeVerticalTrack(hostFrameCocoa: req.hostFrameCocoa, edge: req.resolvedEdge)
        let normY = req.dockOptions.effectiveNormalizedY(for: req.resolvedEdge)
        let rawY = track.centerY(forNormalizedY: normY) - panelH * 0.5
        let clampedY = clampSideVerticalOriginY(rawY, panelHeight: panelH, visibleScreenFrame: req.visibleScreenFrame)

        return CornerPetSolvedLayout(
            petFrameCocoa: CGRect(x: rawX.rounded(), y: clampedY.rounded(), width: panelW, height: panelH),
            cornerControlsHotzoneCocoa: req.hotzone,
            baseStageSize: CGSize(width: panelW, height: panelH),
            ledgeLineLocalY: panelH,
            resolvedEdge: req.resolvedEdge,
            usesDedicatedSidePeek: true,
            sideWallLineLocalX: wallLineLocalX
        )
    }

    private static func solveRotatedSideEdgeLayout(_ req: RotatedSideLayoutRequest) -> CornerPetSolvedLayout {
        let metrics = req.metrics
        let panelW = metrics.stageHeight
        let panelH = metrics.stageWidth
        let ledgeY = metrics.ledgeLocalY
        let pawOverhang = metrics.pawDistanceFromBottom
        let rawX: CGFloat = req.resolvedEdge == .rightEdge
            ? req.hostFrameCocoa.maxX - pawOverhang
            : req.hostFrameCocoa.minX - ledgeY

        let track = sideEdgeVerticalTrack(hostFrameCocoa: req.hostFrameCocoa, edge: req.resolvedEdge)
        let normY = req.dockOptions.effectiveNormalizedY(for: req.resolvedEdge)
        let rawY = track.centerY(forNormalizedY: normY) - panelH * 0.5
        let clampedY = clampSideVerticalOriginY(rawY, panelHeight: panelH, visibleScreenFrame: req.visibleScreenFrame)

        return CornerPetSolvedLayout(
            petFrameCocoa: CGRect(x: rawX.rounded(), y: clampedY.rounded(), width: panelW, height: panelH),
            cornerControlsHotzoneCocoa: req.hotzone,
            baseStageSize: req.baseSize,
            ledgeLineLocalY: ledgeY,
            resolvedEdge: req.resolvedEdge,
            usesDedicatedSidePeek: false
        )
    }

    /// 仅在非左右外侧（`.topRight` / `.bottomLeft`）且开启偏好时启用害羞躲避；窗口外侧不遮挡控件，始终禁用避让
    static func shouldAllowShyAvoidance(
        avoidPreference: Bool,
        resolvedEdge: CornerPetResolvedDockEdge
    ) -> Bool {
        avoidPreference && !resolvedEdge.isSideEdge
    }

    private static func clampSideVerticalOriginY(
        _ originY: CGFloat,
        panelHeight: CGFloat,
        visibleScreenFrame: CGRect?
    ) -> CGFloat {
        guard let screen = visibleScreenFrame, !screen.isEmpty else { return originY }
        let minY = screen.minY + screenSafetyMarginPt
        let maxY = screen.maxY - screenSafetyMarginPt - panelHeight
        return minY <= maxY ? min(max(originY, minY), maxY) : maxY
    }
}
