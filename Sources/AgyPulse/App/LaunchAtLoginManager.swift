import AgyPulseCore
import AppKit
import Foundation
import Observation
import ServiceManagement

/// 基于系统 ServiceManagement (SMAppService.mainApp) 的开机自启管理器（非 .app 环境安全降级不崩溃）
@MainActor
@Observable
public final class LaunchAtLoginManager {
    public static let shared = LaunchAtLoginManager()

    public private(set) var state: LaunchAtLoginState = .disabled
    public private(set) var lastNoticeMessage: String?

    private let bundleURL: URL
    private let bundleIdentifier: String?

    public init(
        bundleURL: URL = Bundle.main.bundleURL,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) {
        self.bundleURL = bundleURL
        self.bundleIdentifier = bundleIdentifier
        refreshStatus()
    }

    /// 当前运行环境是否为支持 SMAppService 的标准 `.app` 应用包
    public var isRunningInsideAppBundle: Bool {
        LaunchAtLoginEvaluator.isValidAppBundle(
            bundleURL: bundleURL,
            bundleIdentifier: bundleIdentifier
        )
    }

    /// 当前是否处于已开启开机自启状态
    public var isEnabled: Bool {
        state == .enabled
    }

    /// 重新读取系统登录项当前注册状态
    public func refreshStatus() {
        guard isRunningInsideAppBundle else {
            state = .unavailableInDevMode
            return
        }
        let rawStatus = SMAppService.mainApp.status.rawValue
        state = LaunchAtLoginEvaluator.mapServiceStatusRawValue(rawStatus, isAppBundle: true)
    }

    /// 切换开机自启开关；在调试模式或未签名受限环境下捕获全部异常并更新友好提示
    public func toggleLaunchAtLogin() {
        setLaunchAtLogin(enabled: state != .enabled)
    }

    /// 显式开启或关闭开机自启
    public func setLaunchAtLogin(enabled: Bool) {
        guard isRunningInsideAppBundle else {
            state = .unavailableInDevMode
            lastNoticeMessage = L10n.tr(
                "需通过打包后的 AgyPulse.app 运行方可配置开机自启",
                en: "Launch at login requires running the packaged AgyPulse.app"
            )
            return
        }

        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            lastNoticeMessage = nil
        } catch {
            lastNoticeMessage = L10n.tr(
                "登录项变更未生效：\(error.localizedDescription)",
                en: "Login item update failed: \(error.localizedDescription)"
            )
        }
        refreshStatus()
    }

    /// 一键打开「系统设置 -> 通用 -> 登录项」面板
    @discardableResult
    public func openLoginItemsSettings() -> Bool {
        SMAppService.openSystemSettingsLoginItems()
        return true
    }
}
