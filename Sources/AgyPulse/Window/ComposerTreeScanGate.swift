import Foundation

/// 仅合并同一区域连续未命中的深度补查。位置变化或恢复时立即重查。
struct ComposerTreeScanGate {
    private var zone: CGRect?
    private var lastScan: TimeInterval = 0
    private var lastRequest: TimeInterval = 0
    private var consecutiveMisses = 0

    mutating func shouldScan(zone current: CGRect, now: TimeInterval, recovering: Bool, routine: Bool = false) -> Bool {
        let restart = recovering || zone != current || now < lastRequest || (!routine && now - lastRequest >= 1.5)
        lastRequest = now
        if restart { consecutiveMisses = 0 }
        // 定时兜底本身就比交互间隔长，不能每次都当成新一轮交互。
        let interval: TimeInterval = routine ? 12 : (consecutiveMisses >= 2 ? 3 : 1.5)
        guard restart || now - lastScan >= interval else { return false }
        zone = current
        lastScan = now
        consecutiveMisses = min(2, consecutiveMisses + 1)
        return true
    }
}
