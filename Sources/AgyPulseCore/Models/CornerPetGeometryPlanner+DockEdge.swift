import CoreGraphics
import Foundation

public extension CornerPetGeometryPlanner {
    /// 左下角 `Settings` 栏顶边线相对宿主底边的高度偏移（pt）
    static let bottomLeftSettingsLedgeHeightPt: CGFloat = 46.0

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
        visibleScreenFrame: CGRect?
    ) -> Bool {
        guard let screen = visibleScreenFrame, !screen.isEmpty else {
            return true
        }
        let topMargin = screen.maxY - hostFrameCocoa.maxY
        return topMargin >= max(40.0, baseHeightPt * 0.52)
    }

    /// 根据停靠选项与屏幕顶部可用余量求解实际生效方位；顶沿空间不足时 `.auto` 回退至用户配置项（默认 `.bottomLeft`）
    static func resolveDockEdge(
        hostFrameCocoa: CGRect,
        baseHeightPt: CGFloat,
        dockPosition: CornerPetDockPosition,
        visibleScreenFrame: CGRect?,
        autoFallbackEdge: CornerPetAutoFallbackEdge = .bottomLeft
    ) -> CornerPetResolvedDockEdge {
        switch dockPosition {
        case .topRight:
            return .topRight
        case .bottomLeft:
            return .bottomLeft
        case .rightEdge:
            return .rightEdge
        case .leftEdge:
            return .leftEdge
        case .auto:
            let topAvailable = isTopEdgeAvailable(
                hostFrameCocoa: hostFrameCocoa,
                baseHeightPt: baseHeightPt,
                visibleScreenFrame: visibleScreenFrame
            )
            return topAvailable ? .topRight : autoFallbackEdge.resolvedDockEdge
        }
    }

    /// 根据宿主窗口 Frame、缩放、停靠选项及屏幕可见区域，求解顶沿、左下角设置上方或左右侧边探头的恒定包络矩形
    static func solveLayout(
        hostFrameCocoa: CGRect,
        spec: CornerPetRigSpec,
        scale: Double,
        dockOptions: CornerPetDockLayoutOptions,
        visibleScreenFrame: CGRect?
    ) -> CornerPetSolvedLayout {
        let topLayout = solveLayout(
            hostFrameCocoa: hostFrameCocoa,
            spec: spec,
            scale: scale,
            visibleScreenFrame: visibleScreenFrame
        )
        let resolvedEdge = resolveDockEdge(
            hostFrameCocoa: hostFrameCocoa,
            baseHeightPt: topLayout.baseStageSize.height,
            dockPosition: dockOptions.dockPosition,
            visibleScreenFrame: visibleScreenFrame,
            autoFallbackEdge: dockOptions.autoFallbackEdge
        )
        switch resolvedEdge {
        case .topRight:
            return topLayout
        case .bottomLeft:
            return solveBottomLeftLayout(
                hostFrameCocoa: hostFrameCocoa,
                spec: spec,
                scale: scale,
                topLayout: topLayout,
                visibleScreenFrame: visibleScreenFrame
            )
        case .leftEdge, .rightEdge:
            if let sideSpec = spec.sidePeek {
                return solveDedicatedSidePeekLayout(SidePeekLayoutRequest(
                    hostFrameCocoa: hostFrameCocoa,
                    sideSpec: sideSpec,
                    scale: scale,
                    dockOptions: dockOptions,
                    resolvedEdge: resolvedEdge,
                    cornerControlsHotzoneCocoa: topLayout.cornerControlsHotzoneCocoa,
                    visibleScreenFrame: visibleScreenFrame
                ))
            }
            return solveRotatedSideEdgeLayout(RotatedSideLayoutRequest(
                hostFrameCocoa: hostFrameCocoa,
                topLayout: topLayout,
                hasLayeredRig: spec.layeredRig != nil,
                scale: scale,
                dockOptions: dockOptions,
                resolvedEdge: resolvedEdge,
                visibleScreenFrame: visibleScreenFrame
            ))
        }
    }

    /// 将 Cocoa 全局鼠标坐标逆旋转或水平镜像映射到舞台局部顶左上归一化坐标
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
            return resolvedEdge == .leftEdge ? CGPoint(x: 1.0 - px, y: py) : CGPoint(x: px, y: py)
        }
        switch resolvedEdge {
        case .topRight, .bottomLeft:
            return CGPoint(x: px, y: py)
        case .rightEdge:
            return CGPoint(x: 1.0 - py, y: px)
        case .leftEdge:
            return CGPoint(x: py, y: 1.0 - px)
        }
    }

    /// 将 Cocoa 全局鼠标坐标精确映射至当前精灵画框局部顶左上归一化坐标（修复侧边旋转与偏移导致的视线偏差）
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

    private struct RotatedSideLayoutRequest {
        let hostFrameCocoa: CGRect
        let topLayout: CornerPetSolvedLayout
        let hasLayeredRig: Bool
        let scale: Double
        let dockOptions: CornerPetDockLayoutOptions
        let resolvedEdge: CornerPetResolvedDockEdge
        let visibleScreenFrame: CGRect?
    }

    private struct SidePeekLayoutRequest {
        let hostFrameCocoa: CGRect
        let sideSpec: CornerPetSidePeekSpec
        let scale: Double
        let dockOptions: CornerPetDockLayoutOptions
        let resolvedEdge: CornerPetResolvedDockEdge
        let cornerControlsHotzoneCocoa: CGRect
        let visibleScreenFrame: CGRect?
    }

    private static func solveBottomLeftLayout(
        hostFrameCocoa: CGRect,
        spec: CornerPetRigSpec,
        scale: Double,
        topLayout: CornerPetSolvedLayout,
        visibleScreenFrame: CGRect?
    ) -> CornerPetSolvedLayout {
        let clampedScale = CGFloat(CornerPetPreferences.clampScale(scale))
        let baseSize = CGSize(
            width: max(48, (CGFloat(spec.baseWidthPt) * clampedScale).rounded()),
            height: max(32, (CGFloat(spec.baseHeightPt) * clampedScale).rounded())
        )
        let metrics = computeTopLayoutMetrics(
            hostFrameCocoa: hostFrameCocoa,
            spec: spec,
            baseSize: baseSize,
            insetPt: CGFloat(spec.rightEdgeInsetPt) * clampedScale
        )
        let settingsLedgeY = hostFrameCocoa.minY + bottomLeftSettingsLedgeHeightPt
        let rawOriginY = settingsLedgeY - metrics.pawDistanceFromBottom
        let centerX = hostFrameCocoa.minX + min(124.0, max(baseSize.width * 0.5 + 12.0, hostFrameCocoa.width * 0.12))
        let rawOriginX = centerX - metrics.stageWidth * 0.5
        let stageSize = CGSize(width: metrics.stageWidth, height: metrics.stageHeight)
        let clamped = clampOriginToVisibleScreen(
            originX: rawOriginX,
            originY: rawOriginY,
            stageSize: stageSize,
            topTransparentReserve: metrics.topTransparentReserve,
            visibleScreenFrame: visibleScreenFrame
        )
        let upDeltaY = max(0, clamped.y - rawOriginY)
        let finalLedgeLocalY = upDeltaY > 0.25
            ? min(stageSize.height - 8.0, metrics.ledgeLocalY + upDeltaY)
            : metrics.ledgeLocalY
        let petFrame = CGRect(x: clamped.x.rounded(), y: clamped.y.rounded(), width: stageSize.width, height: stageSize.height)
        return CornerPetSolvedLayout(
            petFrameCocoa: petFrame,
            cornerControlsHotzoneCocoa: topLayout.cornerControlsHotzoneCocoa,
            baseStageSize: baseSize,
            ledgeLineLocalY: finalLedgeLocalY,
            resolvedEdge: .bottomLeft
        )
    }

    private struct SideEdgeOriginRequest {
        let hostFrameCocoa: CGRect
        let panelSize: CGSize
        let edge: CornerPetResolvedDockEdge
        let normalizedY: Double
        let visibleScreenFrame: CGRect?
        let clampHorizontal: Bool
    }

    private static func sideEdgeOrigin(_ req: SideEdgeOriginRequest) -> CGPoint {
        let rawX: CGFloat
        if req.edge == .rightEdge {
            let anchorX = req.visibleScreenFrame.map { min(req.hostFrameCocoa.maxX, $0.maxX) } ?? req.hostFrameCocoa.maxX
            rawX = anchorX - req.panelSize.width
        } else {
            let anchorX = req.visibleScreenFrame.map { max(req.hostFrameCocoa.minX, $0.minX) } ?? req.hostFrameCocoa.minX
            rawX = anchorX
        }
        let track = sideEdgeVerticalTrack(hostFrameCocoa: req.hostFrameCocoa, edge: req.edge)
        let rawY = track.centerY(forNormalizedY: req.normalizedY) - req.panelSize.height * 0.5
        if req.clampHorizontal {
            return clampSidePanelOrigin(
                originX: rawX,
                originY: rawY,
                panelSize: req.panelSize,
                visibleScreenFrame: req.visibleScreenFrame
            )
        }
        let clampedY = clampSideVerticalOriginY(rawY, panelHeight: req.panelSize.height, visibleScreenFrame: req.visibleScreenFrame)
        return CGPoint(x: rawX, y: clampedY)
    }

    private static func solveRotatedSideEdgeLayout(_ req: RotatedSideLayoutRequest) -> CornerPetSolvedLayout {
        // 侧边探头将原 stage 旋转 ±90°，因此窗口宽高互换为竖向包络 (stageH × stageW)
        let panelW = req.topLayout.stageSize.height
        let panelH = req.topLayout.stageSize.width
        let reserveBasePt: CGFloat = req.hasLayeredRig ? 4.0 : 18.0
        let pawReservePt = (reserveBasePt * CGFloat(CornerPetPreferences.clampScale(req.scale))).rounded()
        let ledgeY = max(24.0, panelW - pawReservePt)
        let origin = sideEdgeOrigin(SideEdgeOriginRequest(
            hostFrameCocoa: req.hostFrameCocoa,
            panelSize: CGSize(width: panelW, height: panelH),
            edge: req.resolvedEdge,
            normalizedY: req.dockOptions.effectiveNormalizedY(for: req.resolvedEdge),
            visibleScreenFrame: req.visibleScreenFrame,
            clampHorizontal: true
        ))
        return CornerPetSolvedLayout(
            petFrameCocoa: CGRect(x: origin.x.rounded(), y: origin.y.rounded(), width: panelW, height: panelH),
            cornerControlsHotzoneCocoa: req.topLayout.cornerControlsHotzoneCocoa,
            baseStageSize: req.topLayout.baseStageSize,
            ledgeLineLocalY: ledgeY,
            resolvedEdge: req.resolvedEdge
        )
    }

    private static func solveDedicatedSidePeekLayout(_ req: SidePeekLayoutRequest) -> CornerPetSolvedLayout {
        let sideSpec = req.sideSpec
        let cal = CornerPetEdgeCalibration.goldenDefault
        let clampedScale = CGFloat(CornerPetPreferences.clampScale(req.scale)) * CGFloat(cal.sideScaleMultiplier)
        let panelW = max(64, (CGFloat(sideSpec.baseWidthPt) * clampedScale).rounded())
        let panelH = max(64, (CGFloat(sideSpec.baseHeightPt) * clampedScale).rounded())
        let wallLineLocalX: CGFloat = req.resolvedEdge == .rightEdge ? panelW : 0
        let origin = sideEdgeOrigin(SideEdgeOriginRequest(
            hostFrameCocoa: req.hostFrameCocoa,
            panelSize: CGSize(width: panelW, height: panelH),
            edge: req.resolvedEdge,
            normalizedY: req.dockOptions.effectiveNormalizedY(for: req.resolvedEdge),
            visibleScreenFrame: req.visibleScreenFrame,
            clampHorizontal: false
        ))
        return CornerPetSolvedLayout(
            petFrameCocoa: CGRect(x: origin.x.rounded(), y: origin.y.rounded(), width: panelW, height: panelH),
            cornerControlsHotzoneCocoa: req.cornerControlsHotzoneCocoa,
            baseStageSize: CGSize(width: panelW, height: panelH),
            ledgeLineLocalY: panelH,
            resolvedEdge: req.resolvedEdge,
            usesDedicatedSidePeek: true,
            sideWallLineLocalX: wallLineLocalX
        )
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

    private static func clampSidePanelOrigin(
        originX: CGFloat,
        originY: CGFloat,
        panelSize: CGSize,
        visibleScreenFrame: CGRect?
    ) -> CGPoint {
        guard let screen = visibleScreenFrame, !screen.isEmpty else {
            return CGPoint(x: originX, y: originY)
        }
        // 侧边探头时，透明保留底座允许轻微压住屏幕外沿 2pt，不强推回窗口内部导致遮挡内容
        let minX = screen.minX - 6
        let maxX = screen.maxX + 6 - panelSize.width
        let nextX = minX <= maxX ? min(max(originX, minX), maxX) : originX

        let minY = screen.minY + screenSafetyMarginPt
        let maxY = screen.maxY - screenSafetyMarginPt - panelSize.height
        let nextY = minY <= maxY ? min(max(originY, minY), maxY) : maxY
        return CGPoint(x: nextX, y: nextY)
    }
}
