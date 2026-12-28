import CoreGraphics
import Foundation

/// 屏幕上按 Z-Order 从前到后排列的单个可见窗口条目（Quartz 左上角原点坐标系）
public struct ScreenWindowEntry: Equatable, Sendable {
    public let windowID: Int
    public let ownerPID: Int32
    public let ownerName: String
    public let windowName: String?
    public let layer: Int
    public let alpha: Double
    public let boundsQuartz: CGRect

    public init(
        windowID: Int,
        ownerPID: Int32,
        ownerName: String,
        layer: Int,
        alpha: Double,
        boundsQuartz: CGRect,
        windowName: String? = nil
    ) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.windowName = windowName
        self.layer = layer
        self.alpha = alpha
        self.boundsQuartz = boundsQuartz
    }
}

/// 遮挡检测目标上下文（宿主窗口及伴随浮窗进程标识）
public struct WindowOcclusionContext: Equatable, Sendable {
    public let hostWindowID: Int?
    public let hostPID: Int32
    public let selfPID: Int32
    public let selfCompanionWindowID: Int?
    /// 其他同属于 AgyPulse 的伴随窗口 ID（如输入框顶部状态条），不互相误判遮挡或引发 Z-Order 循环重排
    public let additionalCompanionWindowIDs: Set<Int>

    public init(
        hostWindowID: Int?,
        hostPID: Int32,
        selfPID: Int32,
        selfCompanionWindowID: Int?,
        additionalCompanionWindowIDs: Set<Int> = []
    ) {
        self.hostWindowID = hostWindowID
        self.hostPID = hostPID
        self.selfPID = selfPID
        self.selfCompanionWindowID = selfCompanionWindowID
        self.additionalCompanionWindowIDs = additionalCompanionWindowIDs
    }
}

/// 宿主窗口前层遮挡纯逻辑判定器（零 AppKit 副作用，支持确定性单元测试）
public enum WindowOcclusionEvaluator {
    /// 过滤微小型探针窗的最小宽高阈值
    public static let minOccluderDimension: CGFloat = 16
    /// 忽略同属宿主应用、高度极小的隐形顶条/辅助条高度阈值
    public static let minSameAppAuxiliaryHeight: CGFloat = 60
    /// 过滤几乎完全透明的辅助覆盖窗的最低透明度
    public static let minVisibleAlpha: Double = 0.05
    /// 触发隐藏的最小覆盖面积占比（25%）
    public static let minOverlapRatio: Double = 0.25
    /// 系统级状态栏、输入法、HUD 等高层级阈值（高于该层级视为非遮挡窗口）
    public static let maxNormalFloatingLayer: Int = 19

    /// 判断目标矩形在当前屏幕窗口 Z-Order 栈中是否已被宿主之前的真实窗口遮挡
    public static func isTargetOccluded(
        anchorRectQuartz: CGRect,
        context: WindowOcclusionContext,
        windowsFrontToBack: [ScreenWindowEntry],
        minOverlapRatio: Double = Self.minOverlapRatio,
        requireCenterHitShortcut: Bool = true
    ) -> Bool {
        guard anchorRectQuartz.width > 0, anchorRectQuartz.height > 0 else {
            return false
        }
        guard let hostWindowID = context.hostWindowID else {
            // 未能在当前屏幕可见窗口栈中匹配到宿主窗口（如被最小化或切到其他 Space）
            return true
        }

        for entry in windowsFrontToBack {
            if entry.windowID == hostWindowID {
                // 在 Z-Order 中先遇到宿主窗口，说明排在前面的窗口均未遮挡目标区域
                return false
            }
            if shouldIgnoreCandidateWindow(entry, context: context) {
                continue
            }
            if doesOverlapAnchor(
                entry.boundsQuartz,
                anchorRectQuartz: anchorRectQuartz,
                minOverlapRatio: minOverlapRatio,
                requireCenterHitShortcut: requireCenterHitShortcut
            ) {
                return true
            }
        }

        // 遍历完整列表仍未遇到宿主窗口，说明宿主当前不在屏幕上可见
        return true
    }

    /// 纯内存按 Z-Order 从前到后计算指定 Quartz 坐标点命中的顶层常规可见窗口 ID（未命中返回 0）
    public static func topWindowID(
        at pointQuartz: CGPoint,
        in windowsFrontToBack: [ScreenWindowEntry]
    ) -> Int {
        for entry in windowsFrontToBack {
            if entry.alpha <= minVisibleAlpha
                || entry.layer < 0
                || entry.layer > maxNormalFloatingLayer
                || entry.boundsQuartz.width < minOccluderDimension
                || entry.boundsQuartz.height < minOccluderDimension {
                continue
            }
            if entry.boundsQuartz.contains(pointQuartz) {
                return entry.windowID
            }
        }
        return 0
    }

    /// 判断伴随浮窗在当前同层 Z-Order 栈中是否需要重新紧贴宿主窗口正上方
    public static func shouldReorderCompanionAboveHost(
        context: WindowOcclusionContext,
        windowsFrontToBack: [ScreenWindowEntry]
    ) -> Bool {
        guard let hostWindowID = context.hostWindowID,
              let hostIndex = windowsFrontToBack.firstIndex(where: { $0.windowID == hostWindowID }) else {
            return false
        }
        guard let companionID = context.selfCompanionWindowID,
              let companionIndex = windowsFrontToBack.firstIndex(where: { $0.windowID == companionID }) else {
            return true
        }
        if companionIndex > hostIndex {
            return true
        }
        guard companionIndex + 1 < hostIndex else {
            return false
        }
        for index in (companionIndex + 1)..<hostIndex {
            let entry = windowsFrontToBack[index]
            if !shouldIgnoreCandidateWindow(entry, context: context) && entry.layer == 0 {
                return true
            }
        }
        return false
    }

    /// 判断指定屏幕坐标点（Quartz 坐标系）在宿主与伴随窗之前是否已被其他真实窗口遮挡
    public static func isPointOccludedBeforeHost(
        pointQuartz: CGPoint,
        context: WindowOcclusionContext,
        windowsFrontToBack: [ScreenWindowEntry]
    ) -> Bool {
        guard let hostWindowID = context.hostWindowID else {
            return true
        }
        for entry in windowsFrontToBack {
            if entry.windowID == hostWindowID || isAnyCompanionWindow(entry.windowID, in: context) {
                return false
            }
            if shouldIgnoreCandidateWindow(entry, context: context) {
                continue
            }
            if entry.boundsQuartz.contains(pointQuartz) {
                return true
            }
        }
        return true
    }

    /// 从当前屏幕可见窗口栈中选取目标宿主进程的主窗口（同进程存在文件选择框/弹窗时按面积优先锁定主界面，面积相等取 Z-Order 靠前）
    public static func selectPrimaryHostWindow(
        pid: Int32,
        minWidth: CGFloat,
        minHeight: CGFloat,
        windowsFrontToBack: [ScreenWindowEntry],
        windowManagerPIDs: Set<Int32> = []
    ) -> ScreenWindowEntry? {
        let stack = HostWindowStack(
            pid: pid, windows: windowsFrontToBack, minWidth: minWidth, minHeight: minHeight,
            windowManagerPIDs: windowManagerPIDs
        )
        var best: ScreenWindowEntry?
        var bestArea: CGFloat = 0
        for (_, entry) in stack.candidates {
            let area = entry.boundsQuartz.width * entry.boundsQuartz.height
            if best == nil || area > bestArea {
                best = entry
                bestArea = area
            }
        }
        return best
    }

    private static func isAnyCompanionWindow(
        _ windowID: Int,
        in context: WindowOcclusionContext
    ) -> Bool {
        if let companionID = context.selfCompanionWindowID, windowID == companionID {
            return true
        }
        return context.additionalCompanionWindowIDs.contains(windowID)
    }

    private static func shouldIgnoreCandidateWindow(
        _ entry: ScreenWindowEntry,
        context: WindowOcclusionContext
    ) -> Bool {
        if isAnyCompanionWindow(entry.windowID, in: context) {
            return true
        }
        // 刚初始化尚未取得有效 windowNumber 时，避免将未知同进程层误判为遮挡
        if entry.ownerPID == context.selfPID
            && context.selfCompanionWindowID == nil
            && entry.layer > 0 {
            return true
        }
        if entry.alpha <= minVisibleAlpha {
            return true
        }
        if entry.layer < 0 || entry.layer > maxNormalFloatingLayer {
            return true
        }
        if entry.boundsQuartz.width < minOccluderDimension
            || entry.boundsQuartz.height < minOccluderDimension {
            return true
        }
        // 忽略 Electron/Antigravity 自身的窄隐形顶条（如 30pt 标题栏辅助窗）
        if entry.ownerPID == context.hostPID
            && entry.layer == 0
            && entry.boundsQuartz.height < minSameAppAuxiliaryHeight {
            return true
        }
        return false
    }

    private static func doesOverlapAnchor(
        _ occluderRect: CGRect,
        anchorRectQuartz: CGRect,
        minOverlapRatio: Double,
        requireCenterHitShortcut: Bool
    ) -> Bool {
        if requireCenterHitShortcut {
            let anchorCenter = CGPoint(x: anchorRectQuartz.midX, y: anchorRectQuartz.midY)
            if occluderRect.contains(anchorCenter) {
                return true
            }
        }
        let overlap = occluderRect.intersection(anchorRectQuartz)
        guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else {
            return false
        }
        let anchorArea = anchorRectQuartz.width * anchorRectQuartz.height
        guard anchorArea > 0 else { return false }
        let overlapArea = overlap.width * overlap.height
        return (overlapArea / anchorArea) >= minOverlapRatio
    }
}
