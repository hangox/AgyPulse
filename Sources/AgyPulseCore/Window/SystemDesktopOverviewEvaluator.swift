import CoreGraphics
import Foundation

/// 识别 macOS 调度中心（Ctrl+↑）、App Exposé（Ctrl+↓）与显示桌面系统接管态的纯逻辑判定器
public enum SystemDesktopOverviewEvaluator {
    /// 判定当前屏幕可见窗口栈是否正处于调度中心、App Exposé 或显示桌面接管态
    public static func isSystemDesktopOverviewActive(
        windowsFrontToBack: [ScreenWindowEntry],
        windowManagerPIDs: Set<Int32>,
        dockPIDs: Set<Int32>
    ) -> Bool {
        guard !windowManagerPIDs.isEmpty || !dockPIDs.isEmpty else {
            return false
        }

        for entry in windowsFrontToBack {
            guard entry.alpha > WindowOcclusionEvaluator.minVisibleAlpha else {
                continue
            }

            if windowManagerPIDs.contains(entry.ownerPID) {
                if (entry.layer == 18 || entry.layer == 19)
                    && entry.boundsQuartz.width >= 300
                    && entry.boundsQuartz.height >= 300 {
                    return true
                }
                if entry.layer == 14
                    && entry.boundsQuartz.width >= 400
                    && entry.boundsQuartz.height >= 40 {
                    return true
                }
            }

            // 兼容旧版 macOS Dock 承载 Exposé/Show Desktop 的 L18 覆盖层；严格排除 L20 避免误判 Dock 周期层
            if dockPIDs.contains(entry.ownerPID)
                && entry.layer == 18
                && entry.boundsQuartz.width >= 300
                && entry.boundsQuartz.height >= 300 {
                return true
            }
        }
        return false
    }
}
