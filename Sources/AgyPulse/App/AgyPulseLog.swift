import AgyPulseCore
import CoreGraphics
import Foundation
import os

/// AgyPulse 统一结构化诊断日志（仅记录几何尺寸与状态标志，严禁输出会话正文、标题或个人路径）
enum AgyPulseLog {
    static let window = Logger(subsystem: "com.hangox.AgyPulse", category: "window")
    static let panel = Logger(subsystem: "com.hangox.AgyPulse", category: "panel")
    static let layout = Logger(subsystem: "com.hangox.AgyPulse", category: "layout")
    static let analytics = Logger(subsystem: "com.hangox.AgyPulse", category: "analytics")
    static let crash = Logger(subsystem: "com.hangox.AgyPulse", category: "crash")

    static func rectSummary(_ rect: CGRect?) -> String {
        guard let rect else { return "nil" }
        return "\(Int(rect.minX.rounded())),\(Int(rect.minY.rounded())),\(Int(rect.width.rounded()))×\(Int(rect.height.rounded()))"
    }

    static func logTrackedStateChange(previous: TrackedWindowState, next: TrackedWindowState) {
        let shouldLog = previous.hostWindowID != next.hostWindowID
            || previous.shouldShowOverlay != next.shouldShowOverlay
            || previous.isAntigravityActive != next.isAntigravityActive
            || previous.isOccludedByFrontWindow != next.isOccludedByFrontWindow
            || previous.isHostInternalModalActive != next.isHostInternalModalActive
            || previous.isSpaceTransitionActive != next.isSpaceTransitionActive
            || previous.isSystemDesktopOverviewActive != next.isSystemDesktopOverviewActive
            || previous.hostFrameCocoa != next.hostFrameCocoa
            || previous.visibleHostWindows.map(\.windowID) != next.visibleHostWindows.map(\.windowID)
        guard shouldLog else { return }

        let winId = next.hostWindowID ?? -1
        let frame = rectSummary(next.hostFrameCocoa)
        let summary = "winID=\(winId) hosts=\(next.visibleHostWindows.count) show=\(next.shouldShowOverlay) "
            + "active=\(next.isAntigravityActive) occ=\(next.isOccludedByFrontWindow) "
            + "modal=\(next.isHostInternalModalActive) space=\(next.isSpaceTransitionActive) "
            + "ov=\(next.isSystemDesktopOverviewActive) frame=\(frame)"
        window.notice("宿主状态变更 \(summary, privacy: .public)")
    }

    static func logPanelElevation(
        mode: CompanionWindowElevationMode,
        levelRaw: Int,
        winID: Int?,
        isVisible: Bool,
        isTransitioning: Bool
    ) {
        let modeLabel = mode == .elevatedAboveActiveHost ? "elevated" : "attached"
        let id = winID ?? -1
        panel.notice(
            "同步层级 mode=\(modeLabel, privacy: .public) level=\(levelRaw) winID=\(id) vis=\(isVisible) trans=\(isTransitioning)"
        )
    }

    static func resolveHideReason(
        isManuallyHidden: Bool,
        isDropletEnabled: Bool = true,
        tracked: TrackedWindowState
    ) -> String {
        if isManuallyHidden { return "manualHide" }
        if !isDropletEnabled { return "dropletDisabled" }
        if !tracked.shouldShowOverlay { return "overlayHidden" }
        return "noHostFrame"
    }

    static func logPanelHidden(reason: String, wasVisible: Bool, hostWindowID: Int?) {
        let winId = hostWindowID ?? -1
        panel.notice("面板隐藏重置 reason=\(reason, privacy: .public) wasVisible=\(wasVisible) winID=\(winId)")
    }

    static func logPanelTransitionFadeOut(winID: Int?, isVisible: Bool, displacementFrame: CGRect?) {
        let id = winID ?? -1
        let frame = rectSummary(displacementFrame)
        panel.notice("面板进入宿主过渡淡出 winID=\(id) wasVisible=\(isVisible) hostFrame=\(frame, privacy: .public)")
    }

    static func logPanelTransitionReveal(winID: Int?, targetHostFrame: CGRect) {
        let id = winID ?? -1
        let frame = rectSummary(targetHostFrame)
        panel.notice("面板宿主过渡结束淡入 winID=\(id) targetHost=\(frame, privacy: .public)")
    }
}
