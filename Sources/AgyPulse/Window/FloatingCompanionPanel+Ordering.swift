import AgyPulseCore
import AppKit

extension FloatingCompanionPanel {
    /// 映射伴随窗动态层级模式到对应 AppKit 窗口层级（前台活跃或裸露悬停抬升 1 级防止点击压底）
    public static func windowLevel(for mode: CompanionWindowElevationMode) -> NSWindow.Level {
        switch mode {
        case .elevatedAboveActiveHost:
            return NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + 1)
        case .attachedNormal:
            return .normal
        }
    }

    /// 按当前伴随层级模式将面板排序上屏（置前抬升或同层紧贴宿主窗口正上方）
    public func orderForCompanionMode(_ mode: CompanionWindowElevationMode, hostWindowID: Int?) {
        switch mode {
        case .elevatedAboveActiveHost:
            orderFrontRegardless()
        case .attachedNormal:
            guard let hostID = hostWindowID, hostID > 0 else { return }
            order(.above, relativeTo: hostID)
        }
    }
}
