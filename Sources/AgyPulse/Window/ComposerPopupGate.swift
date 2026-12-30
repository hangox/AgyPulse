import AppKit

/// 按交互来源决定检查范围，合并待办时不能让普通键入覆盖已经排队的菜单请求。
enum ComposerPopupIntent: Int, Sendable {
    case routine, typing, focus, hover, menu

    func merging(_ other: Self) -> Self { rawValue >= other.rawValue ? self : other }

    /// 只检查物理键位和修饰键，不读取字符。其他布局仍有焦点、几何与定期全区复核。
    static func isMenuKey(_ code: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        if flags.contains(.command) { return code == 9 } // 粘贴也可能触发补全
        if flags.contains(.control) { return false }
        if flags.contains(.option) { return true }
        switch code {
        case 44, 75, 33, 48: return true // 斜杠、小键盘除号、日文键盘 @、Tab
        case 19: return flags.contains(.shift)
        default: return false
        }
    }
}

struct ComposerPopupGate {
    struct Plan {
        let zone: CGRect
        let scanTree: Bool
        let singleIndex: Int?

        var sampleXs: [Float] {
            let points = ComposerGeometryProbe.buildPointHitSampleXs(for: zone)
            guard let singleIndex, !points.isEmpty else { return points }
            return [points[singleIndex % points.count]]
        }
    }

    private var deepScan = ComposerTreeScanGate()
    private var lastZone: CGRect?
    private var nextIndex = 2

    mutating func plan(
        zone: CGRect, now: UInt64, previous: UInt64, obscured: Bool,
        options: ComposerGeometryProbe.ProbeOptions
    ) -> Plan? {
        let intent = options.popupIntent
        let elapsed = now >= previous ? now - previous : UInt64.max
        let moved = zone != lastZone
        let immediate = options.forceRebind || intent == .menu || obscured
        let interactive = intent == .hover || intent == .focus
        if previous != 0 && !immediate {
            let minimum: UInt64 = intent == .hover ? 180_000_000 : 120_000_000
            if interactive && elapsed < minimum { return nil }
            let forced = options.forcePopupCheck && elapsed >= ComposerGeometryProbe.minForcedPopupIntervalNs
            let routine = options.isHostActive && (moved || elapsed >= ComposerGeometryProbe.popupProbeThrottleNs)
            guard interactive || forced || routine else { return nil }
        }

        lastZone = zone
        let full = deepScan.shouldScan(
            zone: zone, now: Double(now) / 1e9,
            recovering: immediate, routine: intent == .routine
        )
        // 首轮、位置变化、直接交互和恢复均保留五点。相同区域连续阴性时轮转补查，
        // 另一输入法或无焦点菜单仍由周期全查兜底。阳性不会进入阴性复用路径。
        if full || immediate || moved || interactive {
            nextIndex = 2
            return Plan(zone: zone, scanTree: full, singleIndex: nil)
        }
        defer { nextIndex = (nextIndex + 1) % 5 }
        return Plan(zone: zone, scanTree: false, singleIndex: nextIndex)
    }
}

extension ComposerStatusBarController {
    func requestPopupCheck(_ intent: ComposerPopupIntent) {
        pendingForcePopupCheck = true
        pendingPopupIntent = pendingPopupIntent.merging(intent)
    }

    func handleContextMenuPress() {
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay,
              !isHostWindowTransitioning, acceptsHostPointer(at: NSEvent.mouseLocation) else { return }
        typingProbe.cancel()
        schedulePopupRecheck(intent: .menu)
    }
}
