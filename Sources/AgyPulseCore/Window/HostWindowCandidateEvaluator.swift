import CoreGraphics
import Foundation

/// 宿主应用单个无障碍窗口的候选描述符（用于主窗口筛选与原生文件弹窗判定，零 AppKit 副作用）
public struct HostAXWindowDescriptor: Equatable, Sendable {
    public let index: Int
    public let windowID: Int?
    public let frameQuartz: CGRect
    public let role: String?
    public let subrole: String?
    public let identifier: String?
    public let title: String?
    public let isMinimized: Bool
    public let isModal: Bool
    public let isFocusedWindow: Bool
    public let isMainWindow: Bool
    /// `nil` 表示单窗口快路径尚未深扫；`true`/`false` 表示已实测内部是否含 `AXWebArea`
    public let hasWebArea: Bool?

    public init(
        index: Int,
        frameQuartz: CGRect,
        role: String?,
        subrole: String?,
        windowID: Int? = nil,
        identifier: String? = nil,
        title: String? = nil,
        isMinimized: Bool = false,
        isModal: Bool = false,
        isFocusedWindow: Bool = false,
        isMainWindow: Bool = false,
        hasWebArea: Bool? = nil
    ) {
        self.index = index
        self.windowID = windowID
        self.frameQuartz = frameQuartz
        self.role = role
        self.subrole = subrole
        self.identifier = identifier
        self.title = title
        self.isMinimized = isMinimized
        self.isModal = isModal
        self.isFocusedWindow = isFocusedWindow
        self.isMainWindow = isMainWindow
        self.hasWebArea = hasWebArea
    }

    /// 复制当前描述符并覆写 `hasWebArea` 探测结果，消除多处逐字段重构造重复
    public func withHasWebArea(_ value: Bool?) -> HostAXWindowDescriptor {
        HostAXWindowDescriptor(
            index: index,
            frameQuartz: frameQuartz,
            role: role,
            subrole: subrole,
            windowID: windowID,
            identifier: identifier,
            title: title,
            isMinimized: isMinimized,
            isModal: isModal,
            isFocusedWindow: isFocusedWindow,
            isMainWindow: isMainWindow,
            hasWebArea: value
        )
    }
}

/// 宿主主窗口候选筛选与原生文件选择面板（`NSOpenPanel` / `NSSavePanel`）纯逻辑判定器
public enum HostWindowCandidateEvaluator: Sendable {
    private static let filePanelIdentifierKeywords: [String] = [
        "open-panel", "save-panel", "openpanel", "savepanel",
        "nsopenpanel", "nssavepanel", "file-dialog", "filedialog",
        "open_panel", "save_panel",
    ]
    private static let nativeModalSubroles: Set<String> = [
        "AXDialog", "AXSheet", "AXSystemDialog",
    ]

    /// 判断无障碍窗口 `AXIdentifier` 是否命中系统文件打开/保存面板特征
    public static func isSystemFilePanelIdentifier(_ identifier: String?) -> Bool {
        guard let raw = identifier else { return false }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return false }
        return filePanelIdentifierKeywords.contains { normalized.contains($0) }
    }

    /// 判断屏幕 Z-Order 窗口条目是否为系统跨进程 XPC 文件面板（如 `Open and Save Panel Service`）
    public static func isSystemFilePanelCGWindow(_ entry: ScreenWindowEntry) -> Bool {
        guard entry.alpha > WindowOcclusionEvaluator.minVisibleAlpha,
              entry.boundsQuartz.width >= 180,
              entry.boundsQuartz.height >= 100 else {
            return false
        }
        let owner = entry.ownerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return owner.contains("open and save panel") || owner.contains("openandsavepanel")
    }

    /// 判断候选无障碍窗口是否允许作为 Antigravity 宿主主窗口（拒绝 `subrole == nil`、模态框、文件面板及无 `AXWebArea` 窗）
    public static func isEligibleHostAXWindow(_ desc: HostAXWindowDescriptor) -> Bool {
        if desc.isMinimized || desc.isModal {
            return false
        }
        if let role = desc.role, role != "AXWindow" {
            return false
        }
        guard desc.subrole == "AXStandardWindow" else {
            return false
        }
        if isSystemFilePanelIdentifier(desc.identifier) {
            return false
        }
        if desc.hasWebArea == false {
            return false
        }
        return true
    }

    /// 过滤不合法子窗/文件面板后按「已含 AXWebArea > 当前焦点 > 主窗标记 > 最大面积」排列宿主候选索引
    public static func orderedHostCandidateIndices(from descriptors: [HostAXWindowDescriptor]) -> [Int] {
        descriptors
            .filter { isEligibleHostAXWindow($0) }
            .sorted { lhs, rhs in
                let lhsHasWeb = lhs.hasWebArea == true
                let rhsHasWeb = rhs.hasWebArea == true
                if lhsHasWeb != rhsHasWeb {
                    return lhsHasWeb
                }
                if lhs.isFocusedWindow != rhs.isFocusedWindow {
                    return lhs.isFocusedWindow
                }
                if lhs.isMainWindow != rhs.isMainWindow {
                    return lhs.isMainWindow
                }
                let lhsArea = lhs.frameQuartz.width * lhs.frameQuartz.height
                let rhsArea = rhs.frameQuartz.width * rhs.frameQuartz.height
                if abs(lhsArea - rhsArea) > 1.0 {
                    return lhsArea > rhsArea
                }
                return lhs.index < rhs.index
            }
            .map(\.index)
    }

    /// 判断同进程其他 AX 窗口是否为需自动隐身避让的原生模态框或文件选择面板
    public static func isNativeModalOrFilePanelSibling(
        _ sibling: HostAXWindowDescriptor,
        hostFrameQuartz: CGRect,
        isAheadOfHostInZOrder: Bool
    ) -> Bool {
        guard !sibling.isMinimized,
              sibling.frameQuartz.width >= 180,
              sibling.frameQuartz.height >= 100,
              sibling.frameQuartz.intersects(hostFrameQuartz) else {
            return false
        }
        let subrole = sibling.subrole ?? ""
        if sibling.isModal || nativeModalSubroles.contains(subrole) {
            return true
        }
        let looksLikeFilePanel = isSystemFilePanelIdentifier(sibling.identifier)
            || sibling.subrole == nil
            || sibling.hasWebArea == false
        return looksLikeFilePanel && (sibling.isFocusedWindow || isAheadOfHostInZOrder)
    }

    /// 在 CGWindowList 前景窗口栈中检测是否存在排在宿主窗口之前且相交的系统 XPC 文件面板
    public static func hasFrontSystemFilePanel(
        hostWindowID: Int?,
        hostFrameQuartz: CGRect,
        windowsFrontToBack: [ScreenWindowEntry]
    ) -> Bool {
        for entry in windowsFrontToBack {
            if let hostWindowID, entry.windowID == hostWindowID {
                return false
            }
            if isSystemFilePanelCGWindow(entry) && entry.boundsQuartz.intersects(hostFrameQuartz) {
                return true
            }
        }
        return false
    }
}

/// 聊天输入框祖先识别层级（按结构可靠度分级）
public enum ComposerMatchTier: Int, Sendable, Equatable {
    case primaryDOMId = 100
    case surfaceClass = 60
    case textAreaFallback = 20
}

/// 输入框子树内采集到的语义控件特征（区分主会话框与 Subagent 对话框）
public struct ComposerSemanticSignals: Sendable, Equatable {
    public var hasModelSelector: Bool
    public var hasPermissionSelector: Bool
    public var hasMainPlaceholder: Bool
    public var hasSubagentPlaceholder: Bool

    public init(
        hasModelSelector: Bool = false,
        hasPermissionSelector: Bool = false,
        hasMainPlaceholder: Bool = false,
        hasSubagentPlaceholder: Bool = false
    ) {
        self.hasModelSelector = hasModelSelector
        self.hasPermissionSelector = hasPermissionSelector
        self.hasMainPlaceholder = hasMainPlaceholder
        self.hasSubagentPlaceholder = hasSubagentPlaceholder
    }

    /// 识别模型切换触发器文案（主会话独有）
    public static func isModelSelectorDescription(_ description: String) -> Bool {
        description.localizedCaseInsensitiveContains("select model")
            || description.localizedCaseInsensitiveContains("选择模型")
    }

    /// 识别权限预设触发器文案（主会话独有）
    public static func isPermissionSelectorDescription(_ description: String) -> Bool {
        description.localizedCaseInsensitiveContains("agent permissions")
            || description.localizedCaseInsensitiveContains("permissions preset")
    }

    /// 识别主会话输入框空状态占位文案
    public static func isMainComposerPlaceholder(_ text: String) -> Bool {
        text.localizedCaseInsensitiveContains("ask anything")
    }

    /// 识别 Subagent 面板输入框空状态占位文案
    public static func isSubagentComposerPlaceholder(_ text: String) -> Bool {
        text.localizedCaseInsensitiveContains("message subagent")
    }
}

/// 跨 WebArea 全局择优的输入框候选描述
public struct ComposerCandidateDescriptor: Sendable, Equatable {
    public let id: Int
    public let tier: ComposerMatchTier
    public let frameQuartz: CGRect
    public let isFocused: Bool
    public let signals: ComposerSemanticSignals

    public init(
        id: Int,
        tier: ComposerMatchTier,
        frameQuartz: CGRect,
        isFocused: Bool,
        signals: ComposerSemanticSignals
    ) {
        self.id = id
        self.tier = tier
        self.frameQuartz = frameQuartz
        self.isFocused = isFocused
        self.signals = signals
    }
}

/// 主聊天输入框跨面板纯函数筛选器：彻底排除 Subagent 框并在焦点切到右侧分屏时锁定左侧主会话框
public enum ComposerCandidateEvaluator: Sendable {
    public static func score(
        candidate: ComposerCandidateDescriptor,
        hostFrameQuartz: CGRect
    ) -> Int? {
        if candidate.signals.hasSubagentPlaceholder {
            return nil
        }

        var total = candidate.tier.rawValue
        if candidate.signals.hasModelSelector {
            total += 200
        }
        if candidate.signals.hasPermissionSelector {
            total += 120
        }
        if candidate.signals.hasMainPlaceholder {
            total += 80
        }
        if candidate.frameQuartz.midY >= hostFrameQuartz.minY + hostFrameQuartz.height * 0.35 {
            total += 15
        }
        if candidate.isFocused {
            total += 25
        }
        return total
    }

    public static func selectBestCandidateIndex(
        from candidates: [ComposerCandidateDescriptor],
        hostFrameQuartz: CGRect
    ) -> Int? {
        var best: (descriptor: ComposerCandidateDescriptor, score: Int)?
        for candidate in candidates {
            guard let candidateScore = score(candidate: candidate, hostFrameQuartz: hostFrameQuartz) else {
                continue
            }
            guard let currentBest = best else {
                best = (candidate, candidateScore)
                continue
            }
            if isBetterCandidate(candidate, score: candidateScore, than: currentBest.descriptor, score: currentBest.score) {
                best = (candidate, candidateScore)
            }
        }
        return best?.descriptor.id
    }

    private static func isBetterCandidate(
        _ lhs: ComposerCandidateDescriptor,
        score lhsScore: Int,
        than rhs: ComposerCandidateDescriptor,
        score rhsScore: Int
    ) -> Bool {
        if lhsScore != rhsScore {
            return lhsScore > rhsScore
        }
        if abs(lhs.frameQuartz.minX - rhs.frameQuartz.minX) > 4.0 {
            return lhs.frameQuartz.minX < rhs.frameQuartz.minX
        }
        let lhsArea = lhs.frameQuartz.width * lhs.frameQuartz.height
        let rhsArea = rhs.frameQuartz.width * rhs.frameQuartz.height
        return lhsArea > rhsArea
    }
}
