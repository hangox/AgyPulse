import AgyPulseCore
import Foundation
import Sparkle

// MARK: - SPUUpdaterDelegate（主线程生命周期与状态同步）

extension AppUpdateManager: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        _ = updater
        if !isOnboardingCompletedFlag, updateCheck != .updates {
            throw NSError(
                domain: "com.hangox.AgyPulse.Update",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey: L10n.tr(
                        "首次启动引导进行中，暂缓后台自动检查更新",
                        en: "Onboarding in progress; deferring background update check"
                    ),
                ]
            )
        }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        setLastCheckedAt(updater.lastUpdateCheckDate ?? Date())
        let info = makeUpdateInfo(from: item)
        if case .readyToInstall = status {
            return
        }
        setStatus(.updateAvailable(info))
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        _ = error
        let checkedAt = updater.lastUpdateCheckDate ?? Date()
        setLastCheckedAt(checkedAt)
        setStatus(.upToDate(checkedAt: checkedAt))
    }

    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        _ = (updater, request)
        setStatus(.downloading(makeUpdateInfo(from: item)))
    }

    func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        _ = updater
        setStatus(.readyToInstall(makeUpdateInfo(from: item)))
    }

    func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: any Error) {
        _ = (updater, item)
        setStatus(.failed(message: localizedErrorMessage(for: error as NSError)))
    }

    func updater(
        _ updater: SPUUpdater,
        userDidMake choice: SPUUserUpdateChoice,
        forUpdate updateItem: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        _ = updater
        switch choice {
        case .skip:
            storeImmediateInstallHandler(nil)
            setStatus(.idle)
        case .dismiss:
            let info = makeUpdateInfo(from: updateItem)
            let nextStatus: AppUpdateStatus = (state.stage == .downloaded || state.stage == .installing)
                ? .readyToInstall(info)
                : .updateAvailable(info)
            setStatus(nextStatus)
        case .install:
            let info = makeUpdateInfo(from: updateItem)
            setStatus(state.stage == .notDownloaded ? .downloading(info) : .readyToInstall(info))
        @unknown default:
            break
        }
    }

    func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        _ = updater
        storeImmediateInstallHandler(immediateInstallHandler)
        setStatus(.readyToInstall(makeUpdateInfo(from: item)))
        return false
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        _ = updater
        onBeforeRelaunch?()
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        _ = updateCheck
        syncSettingsFromUpdater()
        if let nsError = error as NSError? {
            let isBenignError = nsError.domain == SUSparkleErrorDomain && (
                nsError.code == Int(SUError.noUpdateError.rawValue) ||
                nsError.code == Int(SUError.installationCanceledError.rawValue)
            )
            if !isBenignError && !status.hasPendingUpdate {
                setStatus(.failed(message: localizedErrorMessage(for: nsError)))
            }
        }
        endPresentingUpdateUI()
    }
}

// MARK: - SPUStandardUserDriverDelegate（温柔提醒与无 Dock 弹窗聚焦）

extension AppUpdateManager: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        _ = (update, immediateFocus)
        // 后台自动发现新版本时不抢焦点弹窗，交由菜单栏控台与设置页温和提示
        return false
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        MainActor.assumeIsolated {
            let info = self.makeUpdateInfo(from: update)
            if state.stage == .downloaded || state.stage == .installing {
                self.setStatus(.readyToInstall(info))
            } else {
                self.setStatus(.updateAvailable(info))
            }
            if handleShowingUpdate || state.userInitiated {
                self.beginPresentingUpdateUI()
            }
        }
    }

    nonisolated func standardUserDriverWillShowModalAlert() {
        MainActor.assumeIsolated {
            self.beginPresentingUpdateUI()
        }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated {
            self.endPresentingUpdateUI()
        }
    }
}
