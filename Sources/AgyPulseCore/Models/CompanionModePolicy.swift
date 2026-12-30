import Foundation

/// 只投影运行时开关，保留全局与宿主各自的经典偏好。
public struct CompanionModePolicy: Equatable, Sendable {
    public let unified: Bool
    public let effectiveShowDroplet: Bool
    public let effectiveShowStatusBar: Bool

    public init(_ preferences: DropletDisplayPreferences, host: ComposerHostProfile = .antigravity) {
        unified = preferences.unifiedStatusBarEnabled
        effectiveShowDroplet = host == .antigravity && !unified && preferences.showDroplet
        effectiveShowStatusBar = (host == .antigravity || preferences.enableCodexStatusBar)
            && (unified || preferences.resolvedStatusBarHostPreferences(for: host).showComposerStatusBar)
    }

    public enum Tab: String, Sendable, CaseIterable {
        case overview, steps
    }

    public static func tabs(for host: ComposerHostProfile) -> [Tab] {
        host == .antigravity ? Tab.allCases : [.overview]
    }

    public static func showsTabSwitcher(for host: ComposerHostProfile) -> Bool {
        tabs(for: host).count > 1
    }

    public static func zone(x: CGFloat, trailingStart: CGFloat, host: ComposerHostProfile) -> Tab {
        host == .antigravity && x >= trailingStart ? .steps : .overview
    }

    public static func selection(active: Tab?, tapped: Tab, pinned: Bool) -> Tab? {
        active == tapped && !pinned ? nil : tapped
    }

    public enum Placement: Equatable, Sendable {
        case attached, hidden, capsule, wait
    }

    public func placement(trusted: Bool, found: Bool, missingFor: TimeInterval) -> Placement {
        if trusted && found { return .attached }
        guard unified else { return .hidden }
        return !trusted || missingFor >= 0.5 ? .capsule : .wait
    }
}

public enum AlertOverlayHostRouter {
    public enum Host: Sendable { case droplet, statusBar, capsule }
    public enum Alert: Sendable { case disk, audit, recap }

    public static func host(unified: Bool, compact: Bool) -> Host {
        unified ? (compact ? .capsule : .statusBar) : .droplet
    }

    public static func highest(disk: Bool, audit: Bool, recap: Bool) -> Alert? {
        if disk { return .disk }
        if audit { return .audit }
        return recap ? .recap : nil
    }
}
