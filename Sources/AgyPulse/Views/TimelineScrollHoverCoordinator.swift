import AppKit
import SwiftUI

/// 非响应式时间轴滚动与单行悬停协调器（不遵循 Observable/@Observable，滚动期间零视图刷新）
@MainActor
public final class TimelineScrollHoverCoordinator {
    /// 滚动停止后的冷却延迟（90ms 稳定期结束后再恢复唯一停靠行悬停高亮）
    private static let scrollSettleDelayNs: UInt64 = 90_000_000

    public private(set) var isScrolling: Bool = false

    private var activeHoverRowId: Int?
    private var activeHoverClearer: (() -> Void)?
    private var pendingHoverRowId: Int?
    private var pendingHoverActivator: (() -> Void)?
    private var settleTask: Task<Void, Never>?

    public init() {}

    /// 同步更新底层滚动活动状态（开始滚动立即清掉当前唯一高亮；停止稳定后唤醒光标当前所在行）
    public func setScrolling(_ active: Bool) {
        if active {
            settleTask?.cancel()
            settleTask = nil
            guard !isScrolling else { return }
            isScrolling = true
            clearActiveHover()
        } else {
            guard isScrolling else { return }
            settleTask?.cancel()
            settleTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: Self.scrollSettleDelayNs)
                guard !Task.isCancelled, let self else { return }
                self.isScrolling = false
                self.settleTask = nil
                self.activatePendingHoverIfNeeded()
            }
        }
    }

    /// 登记单行悬停（滚动中仅暂存待激活回调，静止时立即独占高亮并清除旧行）
    public func handleHoverChanged(
        rowId: Int,
        hovering: Bool,
        activate: @escaping () -> Void,
        clear: @escaping () -> Void
    ) {
        if hovering {
            if isScrolling {
                pendingHoverRowId = rowId
                pendingHoverActivator = { [weak self] in
                    guard let self, !self.isScrolling else { return }
                    self.promoteActiveHover(rowId: rowId, activate: activate, clear: clear)
                }
                return
            }
            pendingHoverRowId = nil
            pendingHoverActivator = nil
            promoteActiveHover(rowId: rowId, activate: activate, clear: clear)
        } else {
            if pendingHoverRowId == rowId {
                pendingHoverRowId = nil
                pendingHoverActivator = nil
            }
            if activeHoverRowId == rowId {
                activeHoverRowId = nil
                activeHoverClearer = nil
                clear()
            }
        }
    }

    /// 行视图销毁卸载时注销全部残余悬停回调
    public func unregisterRow(rowId: Int) {
        if pendingHoverRowId == rowId {
            pendingHoverRowId = nil
            pendingHoverActivator = nil
        }
        if activeHoverRowId == rowId {
            activeHoverRowId = nil
            activeHoverClearer = nil
        }
    }

    private func promoteActiveHover(
        rowId: Int,
        activate: () -> Void,
        clear: @escaping () -> Void
    ) {
        if let prevId = activeHoverRowId, prevId != rowId {
            activeHoverClearer?()
        }
        activeHoverRowId = rowId
        activeHoverClearer = clear
        activate()
    }

    private func clearActiveHover() {
        let clearer = activeHoverClearer
        activeHoverRowId = nil
        activeHoverClearer = nil
        clearer?()
    }

    private func activatePendingHoverIfNeeded() {
        guard !isScrolling, let activator = pendingHoverActivator else { return }
        pendingHoverRowId = nil
        pendingHoverActivator = nil
        activator()
    }
}

public extension View {
    /// 监听 ScrollView 的交互/惯性滚动生命周期，以极低开销同步到滚动协调器
    @ViewBuilder
    func observeScrollActivity(_ onScrollingChanged: @escaping @MainActor (Bool) -> Void) -> some View {
        if #available(macOS 15.0, *) {
            self.onScrollPhaseChange { _, newPhase in
                onScrollingChanged(newPhase != .idle)
            }
        } else {
            self.background(LegacyScrollActivityObserverView(onScrollingChanged: onScrollingChanged))
        }
    }
}

/// macOS 14 回退监听宿主 NSScrollView 实时滚动通知的零尺寸桥接视图
private struct LegacyScrollActivityObserverView: NSViewRepresentable {
    let onScrollingChanged: @MainActor (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onScrollingChanged: onScrollingChanged)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.wantsLayer = false
        DispatchQueue.main.async { [weak view] in
            guard let scrollView = view?.enclosingScrollView else { return }
            context.coordinator.attach(to: scrollView)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onScrollingChanged = onScrollingChanged
        DispatchQueue.main.async { [weak nsView] in
            guard let scrollView = nsView?.enclosingScrollView else { return }
            context.coordinator.attach(to: scrollView)
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator {
        var onScrollingChanged: @MainActor (Bool) -> Void
        private weak var observedScrollView: NSScrollView?
        private var tokens: [NSObjectProtocol] = []

        init(onScrollingChanged: @escaping @MainActor (Bool) -> Void) {
            self.onScrollingChanged = onScrollingChanged
        }

        func attach(to scrollView: NSScrollView) {
            guard observedScrollView !== scrollView else { return }
            detach()
            observedScrollView = scrollView
            let center = NotificationCenter.default
            let startToken = center.addObserver(
                forName: NSScrollView.willStartLiveScrollNotification,
                object: scrollView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onScrollingChanged(true)
                }
            }
            let endToken = center.addObserver(
                forName: NSScrollView.didEndLiveScrollNotification,
                object: scrollView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onScrollingChanged(false)
                }
            }
            tokens = [startToken, endToken]
        }

        func detach() {
            let center = NotificationCenter.default
            for token in tokens {
                center.removeObserver(token)
            }
            tokens.removeAll()
            observedScrollView = nil
        }
    }
}
