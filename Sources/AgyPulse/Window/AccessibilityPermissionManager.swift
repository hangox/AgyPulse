import AgyPulseCore
import AppKit
import ApplicationServices
import Foundation
import Observation

/// macOS 辅助功能权限状态检测、响应式监控、授权跳转与文件拖拽管理器
@MainActor
@Observable
public final class AccessibilityPermissionManager {
    public static let shared = AccessibilityPermissionManager()

    /// 权限状态按需轮询间隔（500ms）
    private static let monitorIntervalNs: UInt64 = 500_000_000

    /// 系统辅助功能隐私设置 Deep Link
    private static let privacySettingsURLString =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

    /// 当前进程是否已获得系统辅助功能信任授权（供设置页与置顶引导窗响应式绑定）
    public private(set) var isAccessibilityTrusted: Bool

    /// 辅助功能状态由未授权切换为已授权时的通知回调
    @ObservationIgnored public var onTrustGranted: (() -> Void)?

    @ObservationIgnored private let trustChecker: @Sendable () -> Bool
    @ObservationIgnored private let targetBundleURL: URL
    @ObservationIgnored private let targetBundleIdentifier: String?
    @ObservationIgnored private var monitorSubscribers = 0
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var hasPromptedAccessibilityInSession = false

    public init(
        trustChecker: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        bundleURL: URL = Bundle.main.bundleURL,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) {
        self.trustChecker = trustChecker
        self.targetBundleURL = bundleURL
        self.targetBundleIdentifier = bundleIdentifier
        self.isAccessibilityTrusted = trustChecker()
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

    /// 主动刷新辅助功能信任状态；若由未授权变为已授权，则触发回调通知窗口追踪器切入 60fps 通道
    @discardableResult
    public func refreshTrustStatus() -> Bool {
        let next = trustChecker()
        if isAccessibilityTrusted != next {
            isAccessibilityTrusted = next
            if next { onTrustGranted?() }
        }
        return next
    }

    /// 注册界面监听订阅：仅在存在可见界面且未授权时按 500ms 轮询，授权或界面关闭后自动停止
    public func beginMonitoring() {
        monitorSubscribers += 1
        guard !refreshTrustStatus(), monitorTask == nil else { return }

        monitorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.monitorIntervalNs)
                guard !Task.isCancelled, let self else { break }
                if self.monitorSubscribers <= 0 || self.refreshTrustStatus() {
                    break
                }
            }
            if !Task.isCancelled { self?.monitorTask = nil }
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
        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let options = [promptKey: kCFBooleanTrue as Any] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// 一键打开「系统设置 -> 隐私与安全性 -> 辅助功能/设备控制和数据访问」面板
    @discardableResult
    public func openAccessibilitySettings() -> Bool {
        openPrivacySettings(urlString: Self.privacySettingsURLString)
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

    private func openPrivacySettings(urlString: String) -> Bool {
        guard let url = URL(string: urlString) else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }
}
