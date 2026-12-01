import Foundation

/// AgyPulse 浮窗 3 态交互枚举（纯 3D 水滴悬浮球直达大块详情面板）
public enum OverlayPhase: String, Codable, Equatable, Sendable, CaseIterable {
    /// 42×42 极简防遮挡 3D 水滴悬浮球（唯一收起态）
    case miniDot
    /// 380×492 瞬时展开详情面板（移出或点击外部或 Esc 自动收起）
    case expandedTransient
    /// 380×492 常驻盯屏展开面板（点亮 📌，屏蔽鼠标移出与外部点击收起）
    case expandedPinned
}

/// 纯 Swift 3 态浮窗状态机（无 UI 框架依赖，100% 可确定性单测）
public struct OverlayStateMachine: Codable, Equatable, Sendable {
    /// 当前所处显示形态
    public private(set) var phase: OverlayPhase
    /// 是否由鼠标悬停触发了瞬时展开（区分 hover 展开与点击展开）
    public private(set) var isHoverExpanded: Bool
    /// 是否已开启常驻盯屏模式（📌）
    public private(set) var isPinned: Bool
    /// 当前是否正处于自由拖拽中
    public private(set) var isDragging: Bool
    /// 本次按下期间是否曾跨过 4pt 防误触拖拽阈值（用于松手时屏蔽单击展开）
    public private(set) var didExceedDragThreshold: Bool
    /// 快捷操作反馈轻提示文案（如 "Toast · Copied"）
    public private(set) var toastMessage: String?
    /// 点击状态条临时展开后，是否在鼠标移入并再次移出时自动收起
    public private(set) var collapseAfterHoverExit: Bool
    /// 本次临时展开后，鼠标是否已移入过面板或水滴交互区（防止尚未移入时误触发移出收起）
    public private(set) var hasEnteredExpandedSinceReveal: Bool

    public init(
        phase: OverlayPhase = .miniDot,
        isPinned: Bool = false
    ) {
        self.phase = phase
        self.isHoverExpanded = false
        self.isPinned = isPinned
        self.isDragging = false
        self.didExceedDragThreshold = false
        self.toastMessage = nil
        self.collapseAfterHoverExit = false
        self.hasEnteredExpandedSinceReveal = false
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.phase = try c.decodeIfPresent(OverlayPhase.self, forKey: .phase) ?? .miniDot
        self.isHoverExpanded = try c.decodeIfPresent(Bool.self, forKey: .isHoverExpanded) ?? false
        self.isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.isDragging = try c.decodeIfPresent(Bool.self, forKey: .isDragging) ?? false
        self.didExceedDragThreshold = try c.decodeIfPresent(Bool.self, forKey: .didExceedDragThreshold) ?? false
        self.toastMessage = try c.decodeIfPresent(String.self, forKey: .toastMessage)
        self.collapseAfterHoverExit = try c.decodeIfPresent(Bool.self, forKey: .collapseAfterHoverExit) ?? false
        self.hasEnteredExpandedSinceReveal = try c.decodeIfPresent(Bool.self, forKey: .hasEnteredExpandedSinceReveal) ?? false
    }

    /// 当前是否处于任一展开详情大面板形态
    public var isExpanded: Bool {
        phase == .expandedTransient || phase == .expandedPinned
    }

    /// 当前是否处于水滴收起态
    public var isCompact: Bool {
        phase == .miniDot
    }

    // MARK: - 鼠标悬停、按压拖拽与点击交互

    /// 鼠标移入或移出水滴/大面板桥接区（指向直接展开大块面板，移开自动收回水滴）
    public mutating func onHoverChanged(_ isHovering: Bool) {
        if isHovering {
            guard !isDragging, !didExceedDragThreshold else { return }
            if phase == .expandedTransient && collapseAfterHoverExit {
                hasEnteredExpandedSinceReveal = true
                return
            }
            guard phase == .miniDot else { return }
            isHoverExpanded = !isPinned
            collapseAfterHoverExit = false
            hasEnteredExpandedSinceReveal = false
            phase = isPinned ? .expandedPinned : .expandedTransient
        } else if phase == .expandedTransient && (isHoverExpanded || (collapseAfterHoverExit && hasEnteredExpandedSinceReveal)) {
            restoreToMiniDot()
        }
    }

    /// 左键在水滴上按下，初始化本轮拖拽判定位移状态
    public mutating func onPointerDown() {
        isDragging = false
        didExceedDragThreshold = false
    }

    /// 左键按住移动：位移超过 AgyMotion.dragThresholdPx (4.0pt) 时进入自由拖拽并收敛瞬时展开面板
    @discardableResult
    public mutating func onPointerDrag(deltaX: Double, deltaY: Double) -> Bool {
        let distance = hypot(deltaX, deltaY)
        if distance > AgyMotion.dragThresholdPx {
            isDragging = true
            didExceedDragThreshold = true
            if phase == .expandedTransient {
                restoreToMiniDot()
            }
        }
        return isDragging
    }

    /// 左键在水滴上松开：若曾触发拖拽则仅结束拖拽不触发点击；双击切换常驻固定大面板，单击按形态响应
    public mutating func onPointerUpOnAnchor(clickCount: Int = 1) {
        let wasDragged = didExceedDragThreshold
        isDragging = false
        didExceedDragThreshold = false
        guard !wasDragged else { return }

        if clickCount >= 2 {
            if isPinned {
                isPinned = false
                restoreToMiniDot()
            } else {
                setPinned(true)
            }
            return
        }

        switch phase {
        case .miniDot:
            isHoverExpanded = false
            phase = isPinned ? .expandedPinned : .expandedTransient
        case .expandedTransient:
            // 若当前为悬停展开，点击后升级为手动锁定展开，消除误收起冲突
            if isHoverExpanded {
                isHoverExpanded = false
            } else {
                restoreToMiniDot()
            }
        case .expandedPinned:
            restoreToMiniDot()
        }
    }

    // MARK: - 主动展开、常驻锁定、外部点击与快捷键事件

    /// 主动展开详情大面板（如菜单栏或状态条触发）
    public mutating func expandDetails(collapseOnHoverExit: Bool = false) {
        guard !isDragging else { return }
        isHoverExpanded = false
        collapseAfterHoverExit = collapseOnHoverExit && !isPinned
        hasEnteredExpandedSinceReveal = false
        phase = isPinned ? .expandedPinned : .expandedTransient
    }

    /// 设置常驻盯屏开关（📌）
    public mutating func setPinned(_ pinned: Bool) {
        isPinned = pinned
        isHoverExpanded = false
        collapseAfterHoverExit = false
        hasEnteredExpandedSinceReveal = false
        if pinned {
            phase = .expandedPinned
        } else if isExpanded {
            phase = .expandedTransient
        }
    }

    /// 切换常驻盯屏开关（📌）
    public mutating func togglePinned() {
        setPinned(!isPinned)
    }

    /// 主动点击收起按钮（右上 ⌄）：无论是否常驻，均收回至 42×42 3D 水滴
    public mutating func collapse() {
        isDragging = false
        didExceedDragThreshold = false
        restoreToMiniDot()
    }

    /// 若当前为非固定的瞬时展开大面板，则先收回水滴（用于宿主窗口拖动期间保持轻量）
    public mutating func collapseTransientIfNeeded() {
        guard phase == .expandedTransient else { return }
        restoreToMiniDot()
    }

    /// 用户在浮窗交互区外部点击：常驻态（📌）屏蔽自动收起，瞬时展开自动收敛回水滴
    public mutating func onOutsideClick() {
        switch phase {
        case .expandedPinned, .miniDot:
            break
        case .expandedTransient:
            restoreToMiniDot()
        }
    }

    /// 用户按下 Esc 键：收起展开大面板回水滴
    public mutating func onEscapePressed() {
        guard isExpanded else { return }
        restoreToMiniDot()
    }

    /// 显示临时轻提示（如复制成功提示）
    public mutating func showToast(_ message: String) {
        toastMessage = message
    }

    /// 清除轻提示
    public mutating func clearToast() {
        toastMessage = nil
    }

    private mutating func restoreToMiniDot() {
        isHoverExpanded = false
        collapseAfterHoverExit = false
        hasEnteredExpandedSinceReveal = false
        phase = .miniDot
    }
}
