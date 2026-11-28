import AgyPulseCore
import AppKit

/// AccessibilityGuideWindowController 窗口快照探测、同层 Z-Order 贴附与多屏可见边界计算扩展
extension AccessibilityGuideWindowController {
    func schedulePostClickZOrderRecheck() {
        guard isSessionActive, !isHiddenForSystemOverview, panel?.isVisible == true else { return }
        DispatchQueue.main.async { [weak self] in
            self?.syncCurrentSettingsZOrderIfNeeded()
        }
    }

    func syncCurrentSettingsZOrderIfNeeded() {
        guard isSessionActive, !isHiddenForSystemOverview, let targetPanel = panel, targetPanel.isVisible else { return }
        let windows = WindowGeometryProbe.readOnScreenWindowsFrontToBack()
        guard !WindowGeometryProbe.isSystemDesktopOverviewActive(in: windows),
              let snapshot = resolveSystemSettingsWindowSnapshot(in: windows) else {
            return
        }
        syncPresentationOrder(for: snapshot, windowsFrontToBack: windows)
    }

    func syncPresentationOrder(
        for snapshot: SystemSettingsWindowSnapshot,
        windowsFrontToBack: [ScreenWindowEntry]
    ) {
        guard isSessionActive, !isHiddenForSystemOverview, let targetPanel = panel else { return }
        let levelChanged = targetPanel.level != .normal
        if levelChanged {
            targetPanel.level = .normal
        }

        let companionID = targetPanel.windowNumber > 0 ? targetPanel.windowNumber : nil
        let context = WindowOcclusionContext(
            hostWindowID: snapshot.windowID,
            hostPID: snapshot.ownerPID,
            selfPID: ProcessInfo.processInfo.processIdentifier,
            selfCompanionWindowID: companionID
        )
        let hostChanged = lastOrderedHostWindowID != snapshot.windowID
        let needsReorder = !targetPanel.isVisible
            || levelChanged
            || hostChanged
            || WindowOcclusionEvaluator.shouldReorderCompanionAboveHost(
                context: context,
                windowsFrontToBack: windowsFrontToBack
            )
        if needsReorder {
            targetPanel.order(.above, relativeTo: snapshot.windowID)
            lastOrderedHostWindowID = snapshot.windowID
        }
    }

    func syncFallbackPresentationOrder() {
        guard isSessionActive, !isHiddenForSystemOverview, let targetPanel = panel else { return }
        lastOrderedHostWindowID = nil
        let levelChanged = targetPanel.level != .floating
        if levelChanged {
            targetPanel.level = .floating
        }
        if !targetPanel.isVisible || levelChanged {
            targetPanel.orderFrontRegardless()
        }
    }

    func resolveSystemSettingsWindowSnapshot(
        in windows: [ScreenWindowEntry]
    ) -> SystemSettingsWindowSnapshot? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: Self.systemSettingsBundleId)
        let pids = Set(apps.map { Int32($0.processIdentifier) })
        guard !pids.isEmpty else { return nil }

        let visibleWindows = windows.filter { entry in
            pids.contains(entry.ownerPID) && entry.layer == 0 && entry.alpha > 0
        }
        let targetWindow = visibleWindows.first {
            $0.boundsQuartz.width >= 480 && $0.boundsQuartz.height >= 360
        } ?? visibleWindows.first {
            $0.boundsQuartz.width >= WindowGeometryProbe.minMainWindowWidth
                && $0.boundsQuartz.height >= WindowGeometryProbe.minMainWindowHeight
        }
        guard let targetWindow else { return nil }

        let frameCocoa = ScreenCoordinateConverter.quartzToCocoa(
            rect: targetWindow.boundsQuartz,
            primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
        )
        return SystemSettingsWindowSnapshot(
            windowID: targetWindow.windowID,
            ownerPID: targetWindow.ownerPID,
            frameCocoa: frameCocoa
        )
    }

    func preferredScreenVisibleFrame(for settingsFrame: CGRect?) -> CGRect? {
        if let settingsFrame {
            let bestScreen = NSScreen.screens.max { lhs, rhs in
                let lhsArea = lhs.frame.intersection(settingsFrame).area
                let rhsArea = rhs.frame.intersection(settingsFrame).area
                return lhsArea < rhsArea
            }
            if let bestScreen, bestScreen.frame.intersects(settingsFrame) {
                return bestScreen.visibleFrame
            }
        }
        let mouseLocation = NSEvent.mouseLocation
        let pointerScreen = NSScreen.screens.first { $0.frame.contains(mouseLocation) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        return pointerScreen?.visibleFrame
    }
}

private extension CGRect {
    var area: CGFloat {
        isNull || isEmpty ? 0 : width * height
    }
}
