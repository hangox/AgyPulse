import Foundation

/// 主界面多处内嵌更新提示的统一快照（驱动状态条微标、抽屉更新行、大面板横幅与菜单栏 Tooltip）
public struct AppUpdateInlinePromptSnapshot: Equatable, Hashable, Sendable {
    public let update: AvailableUpdateInfo
    public let isReadyToInstall: Bool
    public let versionKey: String
    public let headlineText: String
    public let actionTitle: String
    public let compactBadgeText: String
    public let tooltipText: String

    public init(
        update: AvailableUpdateInfo,
        isReadyToInstall: Bool,
        versionKey: String,
        headlineText: String,
        actionTitle: String,
        compactBadgeText: String,
        tooltipText: String
    ) {
        self.update = update
        self.isReadyToInstall = isReadyToInstall
        self.versionKey = versionKey
        self.headlineText = headlineText
        self.actionTitle = actionTitle
        self.compactBadgeText = compactBadgeText
        self.tooltipText = tooltipText
    }
}

/// 纯逻辑更新展示与频控策略（100% 脱离 AppKit 可单测）
public enum AppUpdateInlinePromptPolicy {
    /// 生成跨短版本与构建号的稳定版本去重键
    public static func versionKey(for info: AvailableUpdateInfo) -> String {
        let short = info.shortVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let build = info.buildNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(short)#\(build)"
    }

    /// 判定顶部菜单栏图标右上角是否显示静默圆点角标
    /// 开启自动下载时等包下载就绪再亮起，避免刚发现到下载中之间短暂闪烁；关闭自动下载时发现即亮起
    public static func shouldShowMenuBarBadge(
        status: AppUpdateStatus,
        automaticallyDownloadsUpdates: Bool
    ) -> Bool {
        switch status {
        case .readyToInstall:
            return true
        case .updateAvailable:
            return !automaticallyDownloadsUpdates
        case .idle, .unavailableInDevMode, .checking, .upToDate, .downloading, .failed:
            return false
        }
    }

    /// 构造菜单栏图标悬停 Tooltip；无角标时返回 `nil` 交由外层回退默认应用名
    public static func menuBarToolTip(
        status: AppUpdateStatus,
        automaticallyDownloadsUpdates: Bool
    ) -> String? {
        guard shouldShowMenuBarBadge(
            status: status,
            automaticallyDownloadsUpdates: automaticallyDownloadsUpdates
        ) else {
            return nil
        }
        let appName = AgyPulseCoreInfo.localizedDisplayName
        switch status {
        case .readyToInstall(let info):
            return L10n.tr(
                "\(appName) · \(info.displayVersion) 已就绪，点击重启更新",
                en: "\(appName) · \(info.displayVersion) ready to restart & update"
            )
        case .updateAvailable(let info):
            return L10n.tr(
                "\(appName) · 发现新版本 \(info.displayVersion)",
                en: "\(appName) · Update available: \(info.displayVersion)"
            )
        default:
            return nil
        }
    }

    /// 求解状态条、抽屉与大面板的内嵌更新提示快照（点「×」后本版本静默，下一版本自动重新露出）
    public static func resolveInlinePrompt(
        status: AppUpdateStatus,
        automaticallyDownloadsUpdates: Bool,
        dismissedVersionKey: String?
    ) -> AppUpdateInlinePromptSnapshot? {
        let matched: (info: AvailableUpdateInfo, isReadyToInstall: Bool)?
        switch status {
        case .readyToInstall(let info):
            matched = (info, true)
        case .updateAvailable(let info) where !automaticallyDownloadsUpdates:
            matched = (info, false)
        default:
            matched = nil
        }
        guard let matched else {
            return nil
        }

        let key = versionKey(for: matched.info)
        let normalizedDismissed = dismissedVersionKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalizedDismissed == key {
            return nil
        }

        let ver = matched.info.displayVersion
        let headlineText = matched.isReadyToInstall
            ? L10n.tr("\(ver) 已就绪，重启即生效", en: "\(ver) ready — restart to update")
            : L10n.tr("发现新版本 \(ver)", en: "Update available: \(ver)")
        let actionTitle = matched.isReadyToInstall
            ? L10n.tr("重启更新", en: "Restart & Update")
            : L10n.tr("立即更新", en: "Update Now")
        let compactBadgeText = L10n.tr("新", en: "New")
        let tooltipText = matched.isReadyToInstall
            ? L10n.tr("\(ver) 已就绪，点击展开更新", en: "\(ver) ready — click to update")
            : L10n.tr("发现新版本 \(ver)，点击展开更新", en: "Update \(ver) available — click to update")

        return AppUpdateInlinePromptSnapshot(
            update: matched.info,
            isReadyToInstall: matched.isReadyToInstall,
            versionKey: key,
            headlineText: headlineText,
            actionTitle: actionTitle,
            compactBadgeText: compactBadgeText,
            tooltipText: tooltipText
        )
    }
}
