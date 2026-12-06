import CoreGraphics
import Foundation

/// 从 Antigravity 宿主窗口 AXWebArea.AXURL 提取的实时页面路由信号（需辅助功能权限）
public enum HostRouteSignal: Equatable, Sendable {
    /// 精确命中某个已有会话（路由形如 /c/<conversationId>）
    case conversation(id: String)
    /// 处于尚未发送首条消息的空白新会话页（路由为 / 或 /?project=...）
    case blankNewConversation
}

/// 宿主路由信号瞬态空窗防回弹稳定器（450ms 短保护窗内保留上一有效路由，避免 SPA 切换瞬时 nil 引发标题/mtime 回退抖动）
public struct HostRouteSignalStabilizer: Equatable, Sendable {
    public static let defaultGraceWindowNs: UInt64 = 450_000_000

    public let graceWindowNs: UInt64
    public private(set) var lastValidSignal: HostRouteSignal?
    private var nilWindowStartNs: UInt64?

    public init(graceWindowNs: UInt64 = defaultGraceWindowNs) {
        self.graceWindowNs = graceWindowNs
    }

    /// 输入本次探测结果与单调时钟时间戳（纳秒），返回生效路由信号与是否应调度 140ms 延迟重探
    public mutating func stabilize(
        probed: HostRouteSignal?,
        nowNs: UInt64
    ) -> (effectiveSignal: HostRouteSignal?, shouldScheduleRecheck: Bool) {
        if let probed {
            lastValidSignal = probed
            nilWindowStartNs = nil
            return (probed, false)
        }
        guard let cached = lastValidSignal else {
            nilWindowStartNs = nil
            return (nil, false)
        }
        if let windowStart = nilWindowStartNs {
            let elapsedNs = nowNs >= windowStart ? (nowNs - windowStart) : 0
            if elapsedNs <= graceWindowNs {
                return (cached, true)
            }
            lastValidSignal = nil
            nilWindowStartNs = nil
            return (nil, false)
        }
        nilWindowStartNs = nowNs
        return (cached, true)
    }

    /// 清空缓存路由与空窗起点计时（无辅助功能权限、切回通道 B 或宿主离开屏幕时调用）
    public mutating func reset() {
        lastValidSignal = nil
        nilWindowStartNs = nil
    }
}

/// 单个在屏可见的 Antigravity 宿主常规主窗口描述
public struct TrackedHostWindow: Equatable, Sendable, Identifiable {
    public let windowID: Int
    public let frameCocoa: CGRect
    public let frameQuartz: CGRect
    public let title: String?
    public let isFocused: Bool
    public let isOccludedByFrontWindow: Bool

    public var id: Int { windowID }

    public init(
        windowID: Int,
        frameCocoa: CGRect,
        frameQuartz: CGRect,
        title: String? = nil,
        isFocused: Bool = false,
        isOccludedByFrontWindow: Bool = false
    ) {
        self.windowID = windowID
        self.frameCocoa = frameCocoa
        self.frameQuartz = frameQuartz
        self.title = title
        self.isFocused = isFocused
        self.isOccludedByFrontWindow = isOccludedByFrontWindow
    }
}

/// Antigravity 宿主窗口实时追踪快照
public struct TrackedWindowState: Equatable, Sendable {
    public var isAntigravityActive: Bool
    public var hostWindowID: Int?
    public var hostFrameCocoa: CGRect?
    public var windowTitle: String?
    public var hostRouteSignal: HostRouteSignal?
    public var isAccessibilityTrusted: Bool
    public var isOccludedByFrontWindow: Bool
    /// 宿主虽处后台但鼠标指针正未按键悬停于其裸露可见区域上，用于切回点击瞬间零闪烁预抬升
    public var isPointerHoveringExposedHost: Bool
    /// 「AgyPulse 偏好设置」窗口打开且本应用处于前台时为 true，用于保留桌面水滴球供实时调参预览
    public var isSettingsPreviewActive: Bool
    /// 当前是否处于调度中心（Ctrl+↑）、App Exposé（Ctrl+↓）或显示桌面系统接管态
    public var isSystemDesktopOverviewActive: Bool
    /// 当前是否处于全屏 Space 滑动切换过渡或宿主刚重现未停稳阶段
    public var isSpaceTransitionActive: Bool
    /// 宿主窗口内部当前是否打开了应用级模态弹窗或全屏遮罩（如图片灯箱预览、居中 Dialog、原生 Sheet）
    public var isHostInternalModalActive: Bool
    /// 当前屏幕上可见的 Antigravity 常规主窗口列表（按 Z-Order 从前到后排列）
    public var visibleHostWindows: [TrackedHostWindow]

    public static let initial = TrackedWindowState(
        isAntigravityActive: false,
        hostWindowID: nil,
        hostFrameCocoa: nil,
        windowTitle: nil,
        hostRouteSignal: nil,
        isAccessibilityTrusted: false,
        isOccludedByFrontWindow: false,
        isPointerHoveringExposedHost: false,
        isSettingsPreviewActive: false,
        isSystemDesktopOverviewActive: false,
        isSpaceTransitionActive: false,
        isHostInternalModalActive: false,
        visibleHostWindows: []
    )

    public init(
        isAntigravityActive: Bool,
        hostWindowID: Int? = nil,
        hostFrameCocoa: CGRect?,
        windowTitle: String?,
        hostRouteSignal: HostRouteSignal? = nil,
        isAccessibilityTrusted: Bool,
        isOccludedByFrontWindow: Bool = false,
        isPointerHoveringExposedHost: Bool = false,
        isSettingsPreviewActive: Bool = false,
        isSystemDesktopOverviewActive: Bool = false,
        isSpaceTransitionActive: Bool = false,
        isHostInternalModalActive: Bool = false,
        visibleHostWindows: [TrackedHostWindow] = []
    ) {
        self.isAntigravityActive = isAntigravityActive
        self.hostWindowID = hostWindowID
        self.hostFrameCocoa = hostFrameCocoa
        self.windowTitle = windowTitle
        self.hostRouteSignal = hostRouteSignal
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.isOccludedByFrontWindow = isOccludedByFrontWindow
        self.isPointerHoveringExposedHost = isPointerHoveringExposedHost
        self.isSettingsPreviewActive = isSettingsPreviewActive
        self.isSystemDesktopOverviewActive = isSystemDesktopOverviewActive
        self.isSpaceTransitionActive = isSpaceTransitionActive
        self.isHostInternalModalActive = isHostInternalModalActive
        self.visibleHostWindows = visibleHostWindows
    }

    /// 宿主主窗口当前是否位于任意屏幕当前活跃 Space 内可见
    public var isHostWindowOnScreen: Bool {
        hostWindowID != nil && hostFrameCocoa != nil
    }

    /// 伴随面板动态窗口层级模式（前台活跃或后台裸露悬停预抬升至 normal+1，失焦/遮挡降回同层紧贴宿主不挡其他应用）
    public var companionElevationMode: CompanionWindowElevationMode {
        companionElevationMode(isTargetOccluded: isOccludedByFrontWindow)
    }

    /// 按指定伴随目标自身的遮挡状态独立计算动态窗口层级模式（状态条与水滴各自判定遮挡互不耦合）
    public func companionElevationMode(isTargetOccluded: Bool) -> CompanionWindowElevationMode {
        CompanionWindowElevationPolicy.resolve(
            isHostActive: isAntigravityActive,
            isPointerHoveringExposedHost: isPointerHoveringExposedHost,
            isTargetOccludedByFrontWindow: isTargetOccluded
        )
    }

    /// 只要宿主主窗口位于当前 Space，且未处于系统调度接管、Space 滑动过渡或宿主内部全屏模态弹窗即贴附显示（设置预览态豁免内部模态隐藏）
    public var shouldShowOverlay: Bool {
        !isSystemDesktopOverviewActive
            && !isSpaceTransitionActive
            && !(isHostInternalModalActive && !isSettingsPreviewActive)
            && isHostWindowOnScreen
    }
}

/// 伴随面板动态窗口层级模式（前台活跃防点击压底，失焦/遮挡降回同层紧贴宿主不挡其他应用）
public enum CompanionWindowElevationMode: Equatable, Sendable {
    /// 宿主处于前台或鼠标悬停于宿主裸露区且目标自身未被遮挡：抬升至 normal + 1 (layer = 1)，杜绝点击压底闪烁
    case elevatedAboveActiveHost
    /// 宿主非前台且未悬停裸露区或已被其他窗口遮挡：退回 .normal (layer = 0) 并紧贴宿主正上方，自然被其他应用覆盖
    case attachedNormal
}

/// 伴随窗动态层级与鼠标悬停预抬升纯逻辑判定器（零 AppKit 副作用，支持确定性单元测试）
public enum CompanionWindowElevationPolicy {
    /// 解析伴随目标应处的窗口层级模式
    public static func resolve(
        isHostActive: Bool,
        isPointerHoveringExposedHost: Bool,
        isTargetOccludedByFrontWindow: Bool
    ) -> CompanionWindowElevationMode {
        if (isHostActive || isPointerHoveringExposedHost) && !isTargetOccludedByFrontWindow {
            return .elevatedAboveActiveHost
        }
        return .attachedNormal
    }

    /// 判断当前指针是否落在宿主窗口或伴随浮窗的裸露区（mouseMoved 仅未按键触发防拖窗误抬，mouseDown 落宿主不自撤销）
    public static func evaluatePointerHoverElevation(
        topWindowIDAtPointer: Int,
        hostWindowID: Int?,
        companionWindowIDs: Set<Int>,
        pressedMouseButtons: Int,
        isMouseDownEvent: Bool
    ) -> Bool {
        guard let hostWindowID, hostWindowID > 0, topWindowIDAtPointer > 0 else {
            return false
        }
        let hitsHostOrCompanion = topWindowIDAtPointer == hostWindowID
            || companionWindowIDs.contains(topWindowIDAtPointer)
        if isMouseDownEvent {
            return hitsHostOrCompanion
        }
        return pressedMouseButtons == 0 && hitsHostOrCompanion
    }
}
