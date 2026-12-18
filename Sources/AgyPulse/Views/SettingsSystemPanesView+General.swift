import AgyPulseCore
import SwiftUI

/// 「通用」设置分栏的更新文案与双向绑定扩展（拆出以遵循 SwiftLint 行数规范）
extension SettingsGeneralPaneView {
    var updateStatusSubtitle: String {
        switch updateManager.status {
        case .idle:
            return AppUpdatePolicyEvaluator.formatLastCheckedDescription(lastCheckedAt: updateManager.lastCheckedAt)
        case .unavailableInDevMode(let reason):
            return reason
        case .checking:
            return L10n.tr("正在连接正式版更新源…", en: "Checking stable release feed…")
        case .upToDate(let checkedAt):
            let checked = AppUpdatePolicyEvaluator.formatLastCheckedDescription(lastCheckedAt: checkedAt)
            return L10n.tr("已是最新版本 · \(checked)", en: "Up to date · \(checked)")
        case .updateAvailable(let info):
            return L10n.tr(
                "发现新版本 \(info.displayVersion)，点击右侧按钮查看更新说明并安装",
                en: "Version \(info.displayVersion) available; click to view notes and install"
            )
        case .downloading(let info):
            return L10n.tr("正在后台下载 \(info.displayVersion) 更新包…", en: "Downloading \(info.displayVersion) in background…")
        case .readyToInstall(let info):
            return L10n.tr(
                "\(info.displayVersion) 已就绪，重启应用即可完成替换",
                en: "\(info.displayVersion) ready; restart app to finish updating"
            )
        case .failed(let message):
            return message
        }
    }

    var softwareUpdateFooterText: String {
        if !updateManager.isUpdateSupported {
            return L10n.tr(
                "使用 bun scripts/build-app.ts 打包并从 AgyPulse.app 启动后可启用自动更新。",
                en: "Package with bun scripts/build-app.ts and launch AgyPulse.app to enable auto-updates."
            )
        }
        let autoInstallNote = updateManager.automaticallyDownloadsUpdates
            ? L10n.tr(
                "开启后台自动下载后，新版本会在后台静默下载并在下次退出应用时自动安装，也可随时点击重启立即生效。",
                en: "With auto-download on, updates download silently and install on next quit, or click Restart anytime."
            )
            : L10n.tr(
                "仅接收正式版（Stable）更新，下载包经 EdDSA 与 Apple 公证双重校验后安全替换。",
                en: "Receives Stable releases only, verified via EdDSA and Apple notarization."
            )
        if updateManager.automaticallyChecksForUpdates && updateManager.checkFrequency.checksOnEveryLaunch {
            return L10n.tr(
                "每次启动后自动检查正式版更新（持续运行期间每天兜底检查一次）；",
                en: "Checks stable updates on every launch (and daily while running). "
            ) + autoInstallNote
        }
        return autoInstallNote
    }

    var appLanguageBinding: Binding<AppLanguage> {
        Binding(
            get: { viewModel.dropletPreferences.appLanguage },
            set: { viewModel.setAppLanguage($0) }
        )
    }

    var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLoginManager.isEnabled },
            set: { launchAtLoginManager.setLaunchAtLogin(enabled: $0) }
        )
    }

    var autoCheckUpdatesBinding: Binding<Bool> {
        Binding(
            get: { updateManager.automaticallyChecksForUpdates },
            set: { updateManager.setAutomaticallyChecksForUpdates($0) }
        )
    }

    var checkFrequencyBinding: Binding<AppUpdateCheckFrequency> {
        Binding(
            get: { updateManager.checkFrequency },
            set: { updateManager.setCheckFrequency($0) }
        )
    }

    var autoDownloadUpdatesBinding: Binding<Bool> {
        Binding(
            get: { updateManager.automaticallyDownloadsUpdates },
            set: { updateManager.setAutomaticallyDownloadsUpdates($0) }
        )
    }
}
