import CoreGraphics
import Foundation

/// 一份由前至后的窗口栈只做内存筛选，保留原下标供遮挡与排序复用。
public struct HostWindowStack: Sendable {
    public typealias Entry = (zIdx: Int, entry: ScreenWindowEntry)
    public private(set) var candidates: [Entry] = []
    public private(set) var thumbnailIDs: Set<Int> = []
    public var onlyThumbnails: Bool { candidates.isEmpty && !thumbnailIDs.isEmpty }

    public init(
        pid: Int32, windows: [ScreenWindowEntry], minWidth: CGFloat, minHeight: CGFloat,
        windowManagerPIDs: Set<Int32> = []
    ) {
        for (index, entry) in windows.enumerated() where entry.ownerPID == pid && entry.layer == 0 {
            guard entry.alpha > WindowOcclusionEvaluator.minVisibleAlpha else { continue }
            // 更窄的卡片也要识别，便于原主窗切入侧栏时立即撤下伴随窗。
            if Self.isThumbnail(entry.boundsQuartz, inFront: windows[..<index], windowManagerPIDs: windowManagerPIDs) {
                thumbnailIDs.insert(entry.windowID)
            } else if entry.boundsQuartz.width >= minWidth && entry.boundsQuartz.height >= minHeight {
                candidates.append((index, entry))
            }
        }
    }

    /// 台前调度在卡片前放置手势接收窗。双屏原点可能为负，不能依赖屏幕左缘或固定的 X 坐标。
    private static func isThumbnail(
        _ frame: CGRect, inFront: ArraySlice<ScreenWindowEntry>, windowManagerPIDs: Set<Int32>
    ) -> Bool {
        // 先排除普通大窗。具名手势窗允许较大的成组卡片，匿名时要求两者都在缩略图尺度。
        let side = max(frame.width, frame.height)
        guard !frame.isEmpty, side <= 512 else { return false }
        for overlay in inFront.reversed() {
            guard overlay.layer == 0, overlay.alpha > WindowOcclusionEvaluator.minVisibleAlpha,
                  overlay.ownerName == "WindowManager" || windowManagerPIDs.contains(overlay.ownerPID) else { continue }
            let cover = overlay.boundsQuartz
            let named = overlay.windowName == "Gesture Blocking Overlay"
            guard named || (side <= 320 && max(cover.width, cover.height) <= 320) else { continue }
            let overlap = frame.intersection(cover)
            guard !overlap.isEmpty else { continue }
            let area = overlap.width * overlap.height
            // 覆盖窗名称不可见时，双向覆盖率排除恰好包含小窗口的无关系统面板。
            if area >= frame.width * frame.height * 0.85,
               named || area >= cover.width * cover.height * 0.85 { return true }
        }
        return false
    }
}

extension TrackedWindowState {
    /// 多窗中只撤下缩入侧栏的宿主。原主窗退场时不向其他会话传递旧路由或模态状态。
    public func removingThumbnails(_ ids: Set<Int>) -> Self {
        var next = self
        next.visibleHostWindows.removeAll { ids.contains($0.windowID) }
        guard let hostWindowID, ids.contains(hostWindowID) else { return next }
        let replacement = next.visibleHostWindows.first
        next.hostWindowID = replacement?.windowID
        next.hostFrameCocoa = replacement?.frameCocoa
        next.windowTitle = replacement?.title
        next.isOccludedByFrontWindow = replacement?.isOccludedByFrontWindow ?? false
        next.isHostInternalModalActive = false
        next.isPointerHoveringExposedHost = false
        next.hostRouteSignal = nil
        return next
    }
}
