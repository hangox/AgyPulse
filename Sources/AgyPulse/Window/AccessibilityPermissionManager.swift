import AgyPulseCore
import AppKit
import ApplicationServices
import Foundation
import Observation

/// macOS 系统隐私权限（辅助功能 / 录屏与系统录音）状态检测、响应式监控、授权跳转与文件拖拽管理器
@MainActor
@Observable
public final class AccessibilityPermissionManager {
    public static let shared = AccessibilityPermissionManager()

    /// 权限状态按需轮询间隔（500ms）
    private static let monitorIntervalNs: UInt64 = 500_000_000

    /// 系统辅助功能隐私设置 Deep Link
    private static let privacySettingsURLString =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

    /// 系统屏幕录制隐私设置 Deep Link
    private static let screenCaptureSettingsURLString =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"

    /// 当前进程是否已获得系统辅助功能信任授权（供设置页与置顶引导窗响应式绑定）
    public private(set) var isAccessibilityTrusted: Bool

    /// 当前进程是否已获得系统屏幕录制授权（供设置页与置顶引导窗响应式绑定）
    public private(set) var isScreenCaptureTrusted: Bool

    /// 辅助功能状态由未授权切换为已授权时的通知回调
    @ObservationIgnored public var onTrustGranted: (() -> Void)?

    /// 屏幕录制状态由未授权切换为已授权时的通知回调
    @ObservationIgnored public var onScreenCaptureGranted: (() -> Void)?

    @ObservationIgnored private let trustChecker: @Sendable () -> Bool
    @ObservationIgnored private let screenCaptureChecker: @Sendable () -> Bool
    @ObservationIgnored private let targetBundleURL: URL
    @ObservationIgnored private let targetBundleIdentifier: String?
    @ObservationIgnored private var monitorSubscribers = 0
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var hasPromptedAccessibilityInSession = false
    @ObservationIgnored private var hasPromptedScreenCaptureInSession = false

    public init(
        trustChecker: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        screenCaptureChecker: @escaping @Sendable () -> Bool = {
            BackdropLuminanceSampler.hasScreenCapturePermission
        },
        bundleURL: URL = Bundle.main.bundleURL,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) {
        self.trustChecker = trustChecker
        self.screenCaptureChecker = screenCaptureChecker
        self.targetBundleURL = bundleURL
        self.targetBundleIdentifier = bundleIdentifier
        self.isAccessibilityTrusted = trustChecker()
        self.isScreenCaptureTrusted = screenCaptureChecker()
    }

    /// 当前进程对应的 `.app` 拖拽目标评估结果
    public var dragTarget: AppBundleDragTarget {
        AccessibilityGrantEvaluator.resolveDragTarget(
            bundleURL: targetBundleURL,
            bundleIdentifier: targetBundleIdentifier
        )
    }

    /// 当前进程是否已获得系统辅助功能信任授权（纯读取，不触发回调）
    public func isTrusted() -> Bool {
        trustChecker()
    }

    /// 查询指定权限类型的当前已缓存响应状态
    public func isGranted(for kind: SystemPermissionKind) -> Bool {
        switch kind {
        case .accessibility:
            return isAccessibilityTrusted
        case .screenCapture:
            return isScreenCaptureTrusted
        }
    }

    /// 主动刷新辅助功能信任状态；若由未授权变为已授权，则触发回调通知窗口追踪器切入 60fps 通道
    @discardableResult
    public func refreshTrustStatus() -> Bool {
        refreshFlag(
            current: isAccessibilityTrusted,
            checker: trustChecker,
            assign: { isAccessibilityTrusted = $0 },
            onGranted: onTrustGranted
        )
    }

    /// 主动刷新屏幕录制授权状态；若由未授权变为已授权，则触发回调立即采样并重算背景反色
    @discardableResult
    public func refreshScreenCaptureStatus() -> Bool {
        refreshFlag(
            current: isScreenCaptureTrusted,
            checker: screenCaptureChecker,
            assign: { isScreenCaptureTrusted = $0 },
            onGranted: onScreenCaptureGranted
        )
    }

    /// 按权限类型刷新并返回最新授权状态
    @discardableResult
    public func refreshStatus(for kind: SystemPermissionKind) -> Bool {
        switch kind {
        case .accessibility:
            return refreshTrustStatus()
        case .screenCapture:
            return refreshScreenCaptureStatus()
        }
    }

    /// 同时刷新辅助功能与屏幕录制两项授权状态
    public func refreshAllStatuses() {
        _ = refreshTrustStatus()
        _ = refreshScreenCaptureStatus()
    }

    /// 注册界面监听订阅：仅在存在可见界面且任一权限未授权时按 500ms 轮询，全部授权或界面关闭后自动停止
    public func beginMonitoring() {
        monitorSubscribers += 1
        refreshAllStatuses()
        let needsMonitor = !isAccessibilityTrusted || !isScreenCaptureTrusted
        guard needsMonitor, monitorTask == nil else { return }

        monitorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.monitorIntervalNs)
                guard !Task.isCancelled, let self else { break }
                self.refreshAllStatuses()
                if (self.isAccessibilityTrusted && self.isScreenCaptureTrusted)
                    || self.monitorSubscribers <= 0 {
                    break
                }
            }
            self?.monitorTask = nil
        }
    }

    /// 取消一次界面监听订阅；当所有订阅者关闭时立即释放后台轮询 Task
    public func endMonitoring() {
        monitorSubscribers = max(0, monitorSubscribers - 1)
        if monitorSubscribers == 0 {
            monitorTask?.cancel()
            monitorTask = nil
        }
    }

    /// 若尚未获得辅助功能授权，触发系统原生授权引导弹窗并返回当前信任状态
    @discardableResult
    public func requestAccessibilityPromptIfNeeded() -> Bool {
        if refreshTrustStatus() {
            return true
        }
        // 使用字面量键名构造 CFDictionary，避免直接引用 C 全局可变指针触发 Swift 6 并发告警
        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let options = [promptKey: kCFBooleanTrue as Any] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// 同一会话内仅首次触发一次辅助功能原生授权请求，避免反复弹窗打扰；已授权时直接返回 true
    @discardableResult
    public func requestAccessibilityPromptOnceIfNeeded() -> Bool {
        if refreshTrustStatus() {
            return true
        }
        guard !hasPromptedAccessibilityInSession else {
            return false
        }
        hasPromptedAccessibilityInSession = true
        return requestAccessibilityPromptIfNeeded()
    }

    /// 同一会话内仅首次触发一次屏幕录制原生授权请求，避免反复弹窗打扰；已授权时直接返回 true
    @discardableResult
    public func requestScreenCapturePromptOnceIfNeeded() -> Bool {
        if refreshScreenCaptureStatus() {
            return true
        }
        guard !hasPromptedScreenCaptureInSession else {
            return false
        }
        hasPromptedScreenCaptureInSession = true
        _ = BackdropLuminanceSampler.requestScreenCapturePermission()
        return refreshScreenCaptureStatus()
    }

    /// 按权限类型触发一次会话内原生授权请求
    @discardableResult
    public func requestPromptOnceIfNeeded(for kind: SystemPermissionKind) -> Bool {
        switch kind {
        case .accessibility:
            return requestAccessibilityPromptOnceIfNeeded()
        case .screenCapture:
            return requestScreenCapturePromptOnceIfNeeded()
        }
    }

    /// 一键打开「系统设置 -> 隐私与安全性 -> 辅助功能/设备控制和数据访问」面板
    @discardableResult
    public func openAccessibilitySettings() -> Bool {
        openPrivacySettings(urlString: Self.privacySettingsURLString)
    }

    /// 一键打开「系统设置 -> 隐私与安全性 -> 录屏与系统录音」面板
    @discardableResult
    public func openScreenCaptureSettings() -> Bool {
        openPrivacySettings(urlString: Self.screenCaptureSettingsURLString)
    }

    /// 按权限类型打开对应「系统设置 -> 隐私与安全性」面板
    @discardableResult
    public func openSettings(for kind: SystemPermissionKind) -> Bool {
        switch kind {
        case .accessibility:
            return openAccessibilitySettings()
        case .screenCapture:
            return openScreenCaptureSettings()
        }
    }

    /// 在 Finder 中定位并选中当前 `.app` 包（用于拖拽外的备选确认路径）
    @discardableResult
    public func revealAppInFinder() -> Bool {
        guard let url = dragTarget.bundleURL else {
            return false
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return true
    }

    private func refreshFlag(
        current: Bool,
        checker: @Sendable () -> Bool,
        assign: (Bool) -> Void,
        onGranted: (() -> Void)?
    ) -> Bool {
        let next = checker()
        let becameGranted = !current && next
        if current != next {
            assign(next)
        }
        if becameGranted {
            onGranted?()
        }
        return next
    }

    private func openPrivacySettings(urlString: String) -> Bool {
        guard let url = URL(string: urlString) else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }
}
