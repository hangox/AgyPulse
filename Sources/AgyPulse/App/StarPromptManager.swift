import AgyPulseCore
import AppKit
import Foundation
import Observation

/// 全局求 Star 协调器：负责累计活跃使用门槛、控制横幅显隐、跳转 GitHub 及管理切回庆祝彩蛋
@MainActor
@Observable
public final class StarPromptManager {
    public static let shared = StarPromptManager()

    private let store: StarPromptStore
    public private(set) var state: StarPromptState
    @ObservationIgnored public private(set) var pendingThanksExpiresAt: Date?

    public init(store: StarPromptStore = StarPromptStore()) {
        self.store = store
        self.state = store.load()
    }

    /// 菜单栏控制中心当前是否应该展示高好感求 Star 横幅
    public func shouldShowMenuBarBanner(
        hasPendingUpdate: Bool,
        isAccessibilityTrusted: Bool,
        isOnboardingActive: Bool = false
    ) -> Bool {
        StarPromptPolicy.shouldShowMenuBarBanner(
            state: state,
            hasPendingUpdate: hasPendingUpdate,
            isAccessibilityTrusted: isAccessibilityTrusted,
            isOnboardingActive: isOnboardingActive
        )
    }

    /// 记录一次真实宿主窗口会话活跃度（同日同会话自动去重，已响应或关闭后不再写入）
    public func recordHostSessionActivity(conversationId: String?, now: Date = Date()) {
        let result = StarPromptPolicy.recordActivity(in: state, conversationId: conversationId, date: now)
        guard result.changed else { return }
        state = result.state
        store.save(result.state)
    }

    /// 打开 GitHub 开源仓库引导点 Star：立即永久关闭主动横幅，并激活 3 分钟切回庆祝时间窗
    public func openGitHubForStar(
        now: Date = Date(),
        openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        var next = state
        next.disposition = .starred
        next.updatedAtEpochSec = now.timeIntervalSince1970
        state = next
        store.save(next)
        pendingThanksExpiresAt = now.addingTimeInterval(StarPromptPolicy.starThanksCelebrationWindowSec)
        if let url = URL(string: AgyPulseCoreInfo.repositoryURL) {
            openURL(url)
        }
    }

    /// 打开 GitHub Issues 页面供用户提交问题反馈或功能建议
    public func openGitHubIssues(openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        if let url = URL(string: AgyPulseCoreInfo.issuesPageURL) {
            openURL(url)
        }
    }

    /// 用户手动关闭菜单栏求 Star 横幅：永久不再提示
    public func dismissMenuBarBanner(now: Date = Date()) {
        var next = state
        next.disposition = .dismissed
        next.updatedAtEpochSec = now.timeIntervalSince1970
        state = next
        store.save(next)
    }

    /// 切回 Antigravity 时检查并一次性消费待播的 Star 感谢彩蛋（超时或命中即清零）
    public func consumePendingThanksIfEligible(
        switchedToAntigravityFront: Bool,
        isManuallyHidden: Bool,
        now: Date = Date()
    ) -> Bool {
        guard let expiresAt = pendingThanksExpiresAt else { return false }
        if now > expiresAt {
            pendingThanksExpiresAt = nil
            return false
        }
        guard StarPromptPolicy.shouldTriggerPendingThanks(
            pendingExpiresAt: expiresAt,
            now: now,
            switchedToAntigravityFront: switchedToAntigravityFront,
            isManuallyHidden: isManuallyHidden
        ) else {
            return false
        }
        pendingThanksExpiresAt = nil
        return true
    }
}
