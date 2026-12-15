import AgyPulseCore
import SwiftUI

/// OverlayRootView 的水滴头顶任务微条与高耗警示浮层扩展（控制整体文件与主结构体行数符合 SwiftLint 规范）
extension OverlayRootView {
    func growsUpward(_ direction: HUDExpandDirection) -> Bool {
        direction == .topLeft || direction == .topRight
    }

    func stackAlignment(for direction: HUDExpandDirection) -> Alignment {
        switch direction {
        case .topLeft:
            return .bottomTrailing
        case .topRight:
            return .bottomLeading
        case .bottomLeft:
            return .topTrailing
        case .bottomRight:
            return .topLeading
        }
    }

    func horizontalAlignment(for direction: HUDExpandDirection) -> HorizontalAlignment {
        switch direction {
        case .topLeft, .bottomLeft:
            return .trailing
        case .topRight, .bottomRight:
            return .leading
        }
    }

    /// 水滴头顶极简任务微条浮层（独立于 GlassEffectContainer 避免粘连且全穿透）
    @ViewBuilder
    func taskHintOverlay(direction: HUDExpandDirection) -> some View {
        if !panelController.stateMachine.isExpanded,
           viewModel.isInteractiveHost(forHostWindowID: hostWindowID),
           !viewModel.shouldShowDropletDiskWritePopup,
           !viewModel.shouldShowDropletAuditPopup,
           panelController.stateMachine.toastMessage == nil,
           let hint = viewModel.displayedTaskHint {
            let upward = growsUpward(direction)
            let anchorTrailing = horizontalAlignment(for: direction) == .trailing
            let bleed = DockAnchorCalculator.panelShadowBleed
            let verticalOffset = bleed + DockAnchorCalculator.miniDotSize.height + 6
            let hasRecapPayload = hint.recapPayload != nil

            DropletTaskHintPillView(
                hint: hint,
                isDarkBackdrop: viewModel.resolvedDarkBackdrop,
                layoutSpec: viewModel.taskHintLayoutSpec,
                isGhosted: viewModel.shouldGhostTaskHint,
                onDismissRecap: hasRecapPayload ? { viewModel.dismissDisplayedRecapHint() } : nil
            )
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: TaskHintFramePreferenceKey.self,
                        value: proxy.frame(in: .named(OverlayRootView.coordinateSpaceName))
                    )
                }
            )
            .padding(.leading, anchorTrailing ? 0 : bleed)
            .padding(.trailing, anchorTrailing ? bleed : 0)
            .padding(.top, upward ? 0 : verticalOffset)
            .padding(.bottom, upward ? verticalOffset : 0)
            .transition(.opacity.combined(with: .offset(y: upward ? 3 : -3)))
            .allowsHitTesting(hasRecapPayload)
        }
    }

    /// 水滴上方后台安检高耗警示卡（零焦点可点击，周围空白穿透）
    @ViewBuilder
    func auditAlertOverlay(direction: HUDExpandDirection) -> some View {
        if viewModel.isInteractiveHost(forHostWindowID: hostWindowID),
           !viewModel.shouldShowDropletDiskWritePopup,
           viewModel.shouldShowDropletAuditPopup,
           panelController.stateMachine.toastMessage == nil {
            let upward = growsUpward(direction)
            let anchorTrailing = horizontalAlignment(for: direction) == .trailing
            let bleed = DockAnchorCalculator.panelShadowBleed
            let verticalOffset = bleed + DockAnchorCalculator.miniDotSize.height + 10

            DropletAuditAlertCardView(
                summary: viewModel.effectiveAuditSummary,
                isDarkBackdrop: viewModel.resolvedDarkBackdrop,
                onViewDetails: { viewModel.openAuditDetailsFromDropletPopup() },
                onMuteSession: { viewModel.muteAuditAlertForCurrentSession() }
            )
            .reportInteractiveHitZone(role: .overlay)
            .padding(.leading, anchorTrailing ? 0 : bleed)
            .padding(.trailing, anchorTrailing ? bleed : 0)
            .padding(.top, upward ? 0 : verticalOffset)
            .padding(.bottom, upward ? verticalOffset : 0)
            .transition(.scale(scale: 0.96).combined(with: .opacity))
        }
    }

    /// 水滴上方 SSD 异常写入警示卡（最高告警优先级，零焦点可点击）
    @ViewBuilder
    func diskWriteAlertOverlay(direction: HUDExpandDirection) -> some View {
        if viewModel.isInteractiveHost(forHostWindowID: hostWindowID),
           viewModel.shouldShowDropletDiskWritePopup,
           panelController.stateMachine.toastMessage == nil {
            let upward = growsUpward(direction)
            let anchorTrailing = horizontalAlignment(for: direction) == .trailing
            let bleed = DockAnchorCalculator.panelShadowBleed
            let verticalOffset = bleed + DockAnchorCalculator.miniDotSize.height + 10

            DropletDiskWriteAlertCardView(
                summary: viewModel.effectiveDiskWriteSummary,
                isDarkBackdrop: viewModel.resolvedDarkBackdrop,
                onViewDetails: { viewModel.openDiskWriteDetailsFromDropletPopup() },
                onSnooze: { viewModel.snoozeDiskWriteAlert() }
            )
            .reportInteractiveHitZone(role: .overlay)
            .padding(.leading, anchorTrailing ? 0 : bleed)
            .padding(.trailing, anchorTrailing ? bleed : 0)
            .padding(.top, upward ? 0 : verticalOffset)
            .padding(.bottom, upward ? verticalOffset : 0)
            .transition(.scale(scale: 0.96).combined(with: .opacity))
        }
    }
}
