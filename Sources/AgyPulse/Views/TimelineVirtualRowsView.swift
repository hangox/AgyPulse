import AgyPulseCore
import AppKit
import SwiftUI

/// 基于精确前缀和高度与视口滞回窗口的虚拟时间轴行列表（首帧即给出真实总高，滚动条粗细全程恒定）
struct TimelineVirtualRowsView: View {
    let items: [TimelineRenderItem]
    let showModelTag: Bool
    let isDarkBackdrop: Bool
    let scrollHoverCoordinator: TimelineScrollHoverCoordinator?
    let onCopyPayload: (String) -> Void
    let onLoadMore: (_ userInitiated: Bool) -> Void

    @State private var visibleRange: Range<Int> = 0..<0
    @State private var heightOverrides: [Int: CGFloat] = [:]

    var body: some View {
        let layout = TimelineVirtualLayout(items: items, heightOverrides: heightOverrides)
        let effectiveRange = resolvedEffectiveRange(layout: layout)
        let topHeight = layout.topSpacerHeight(for: effectiveRange)
        let bottomHeight = layout.bottomSpacerHeight(for: effectiveRange)

        VStack(spacing: 0) {
            if topHeight > 0 {
                TimelineWellMiddleBackground(isDarkBackdrop: isDarkBackdrop)
                    .frame(height: topHeight)
            }

            if !effectiveRange.isEmpty {
                ForEach(items[effectiveRange]) { item in
                    TimelineWellRowSlice(
                        item: item,
                        showModelTag: showModelTag,
                        isDarkBackdrop: isDarkBackdrop,
                        scrollHoverCoordinator: scrollHoverCoordinator,
                        onCopyPayload: onCopyPayload,
                        onLoadMore: onLoadMore
                    )
                    .equatable()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured in
                        updateMeasuredHeight(measured, for: item)
                    }
                }
            }

            if bottomHeight > 0 {
                TimelineWellMiddleBackground(isDarkBackdrop: isDarkBackdrop)
                    .frame(height: bottomHeight)
            }
        }
        .background(
            TimelineViewportObserverRepresentable(
                layout: layout,
                currentRange: effectiveRange
            ) { nextRange in
                if visibleRange != nextRange {
                    visibleRange = nextRange
                }
            }
        )
        .onChange(of: items.count) { _, _ in
            pruneOverridesAndClampRange()
        }
        .onChange(of: items.first?.id) { _, _ in
            pruneOverridesAndClampRange()
        }
    }

    private func resolvedEffectiveRange(layout: TimelineVirtualLayout) -> Range<Int> {
        guard layout.count > 0 else { return 0..<0 }
        guard layout.count > TimelineVirtualLayout.directRenderThreshold else { return 0..<layout.count }
        if !visibleRange.isEmpty, visibleRange.lowerBound >= 0, visibleRange.upperBound <= layout.count {
            return visibleRange
        }
        return 0..<min(layout.count, 32)
    }

    private func updateMeasuredHeight(_ measured: CGFloat, for item: TimelineRenderItem) {
        guard measured.isFinite, measured > 0 else { return }
        let expected = TimelineVirtualLayout.collapsedRowHeight(for: item)
        let rounded = ceil(measured)
        if abs(rounded - expected) > 1.0 {
            if let existing = heightOverrides[item.id], abs(existing - rounded) <= 1.0 {
                return
            }
            heightOverrides[item.id] = rounded
        } else if heightOverrides[item.id] != nil {
            heightOverrides.removeValue(forKey: item.id)
        }
    }

    private func pruneOverridesAndClampRange() {
        if !heightOverrides.isEmpty {
            let validIDs = Set(items.map(\.id))
            heightOverrides = heightOverrides.filter { validIDs.contains($0.key) }
        }
        let count = items.count
        if count <= TimelineVirtualLayout.directRenderThreshold {
            visibleRange = 0..<count
        } else if visibleRange.isEmpty || visibleRange.upperBound > count {
            visibleRange = 0..<min(count, 32)
        }
    }
}

/// 零尺寸视口观测桥接视图：仅在滞回区间变化时通知 SwiftUI，绝大部分微幅滚动零重排
private struct TimelineViewportObserverRepresentable: NSViewRepresentable {
    let layout: TimelineVirtualLayout
    let currentRange: Range<Int>
    let onRangeChanged: @MainActor (Range<Int>) -> Void

    func makeNSView(context: Context) -> TimelineViewportObserverNSView {
        let view = TimelineViewportObserverNSView()
        view.configure(layout: layout, currentRange: currentRange, onRangeChanged: onRangeChanged)
        return view
    }

    func updateNSView(_ nsView: TimelineViewportObserverNSView, context: Context) {
        nsView.configure(layout: layout, currentRange: currentRange, onRangeChanged: onRangeChanged)
        nsView.attachIfNeeded()
    }

    static func dismantleNSView(_ nsView: TimelineViewportObserverNSView, coordinator: ()) {
        nsView.detach()
    }
}

@MainActor
private final class TimelineViewportObserverNSView: NSView {
    private var layout = TimelineVirtualLayout(items: [])
    private var lastEmittedRange: Range<Int>?
    private var onRangeChanged: (@MainActor (Range<Int>) -> Void)?
    private weak var observedClipView: NSClipView?
    private var observerTokens: [NSObjectProtocol] = []
    private var pendingAttach = false

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func configure(
        layout: TimelineVirtualLayout,
        currentRange: Range<Int>,
        onRangeChanged: @escaping @MainActor (Range<Int>) -> Void
    ) {
        self.layout = layout
        self.lastEmittedRange = currentRange
        self.onRangeChanged = onRangeChanged
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            detach()
        } else {
            attachIfNeeded()
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        attachIfNeeded()
    }

    func attachIfNeeded() {
        guard window != nil else { return }
        guard let scrollView = enclosingScrollView else {
            guard !pendingAttach else { return }
            pendingAttach = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.pendingAttach = false
                self.attachIfNeeded()
            }
            return
        }

        let clipView = scrollView.contentView
        guard observedClipView !== clipView else { return }
        detach()
        observedClipView = clipView
        clipView.postsBoundsChangedNotifications = true
        clipView.postsFrameChangedNotifications = true

        let center = NotificationCenter.default
        let boundsToken = center.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluateVisibleRange() }
        }
        let frameToken = center.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluateVisibleRange() }
        }
        observerTokens = [boundsToken, frameToken]
        DispatchQueue.main.async { [weak self] in
            self?.evaluateVisibleRange()
        }
    }

    func detach() {
        pendingAttach = false
        let center = NotificationCenter.default
        for token in observerTokens {
            center.removeObserver(token)
        }
        observerTokens.removeAll()
        observedClipView = nil
    }

    private func evaluateVisibleRange() {
        guard window != nil, layout.count > TimelineVirtualLayout.directRenderThreshold else { return }
        let rect = visibleRect
        guard rect.height > 1 else { return }
        let nextRange = layout.resolveVisibleRange(
            visibleMinY: rect.minY,
            visibleMaxY: rect.maxY,
            currentRange: lastEmittedRange
        )
        guard nextRange != lastEmittedRange else { return }
        lastEmittedRange = nextRange
        onRangeChanged?(nextRange)
    }
}
