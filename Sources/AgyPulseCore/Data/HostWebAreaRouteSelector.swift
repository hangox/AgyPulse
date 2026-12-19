import CoreGraphics
import Foundation

/// 单个待择优的 `AXWebArea` 路由候选描述（零 AppKit / AXUIElement 依赖）
public struct HostWebAreaRouteCandidate: Equatable, Sendable {
    public var url: String
    public var title: String?
    public var frameQuartz: CGRect?
    public var hasChildren: Bool

    public init(
        url: String,
        title: String? = nil,
        frameQuartz: CGRect? = nil,
        hasChildren: Bool = true
    ) {
        self.url = url
        self.title = title
        self.frameQuartz = frameQuartz
        self.hasChildren = hasChildren
    }
}

/// 多 `AXWebArea` 场景下的主宿主识别与路由信号择优器（防止内嵌浏览器 localhost 子页劫持主会话路由）
public enum HostWebAreaRouteSelector: Sendable {
    private static let antigravityQueryKeys: Set<String> = [
        "project",
        "tab",
        "conversation",
    ]
    private static let minTitleMatchLength = 4
    private static let fullWindowRatioThreshold: CGFloat = 0.88
    private static let subpanelRatioThreshold: CGFloat = 0.85

    /// 从多个 `AXWebArea` 候选中择优提取真实 Antigravity 主窗口路由信号
    public static func selectBestRouteSignal(
        from candidates: [HostWebAreaRouteCandidate],
        windowFrameQuartz: CGRect?,
        windowTitle: String?
    ) -> HostRouteSignal? {
        var ranked: [EvaluatedCandidate] = []
        ranked.reserveCapacity(candidates.count)

        for (index, candidate) in candidates.enumerated() {
            guard let signal = ActiveSessionResolver.parseHostRouteSignal(fromAXURL: candidate.url) else {
                continue
            }
            let eval = evaluate(
                candidate: candidate,
                index: index,
                signal: signal,
                windowFrameQuartz: windowFrameQuartz,
                windowTitle: windowTitle
            )
            // 明确属于内嵌浏览器子面板且无宿主标题/查询参数的根路径，绝不当作 Antigravity 空白新会话
            if signal == .blankNewConversation
                && !eval.matchesHostTitle
                && !eval.hasAntigravityQueryHint
                && eval.isSubpanelFrame {
                continue
            }
            ranked.append(eval)
        }

        return ranked.max(by: isLowerPriority(lhs:rhs:))?.signal
    }

    /// 返回按「主宿主优先级」降序排列的候选下标（稳定保留原顺序兜底）
    public static func orderedPrimaryHostIndices(
        from candidates: [HostWebAreaRouteCandidate],
        windowFrameQuartz: CGRect?,
        windowTitle: String?
    ) -> [Int] {
        let evaluated = candidates.enumerated().map { index, candidate in
            let signal = ActiveSessionResolver.parseHostRouteSignal(fromAXURL: candidate.url)
            return evaluate(
                candidate: candidate,
                index: index,
                signal: signal,
                windowFrameQuartz: windowFrameQuartz,
                windowTitle: windowTitle
            )
        }
        return evaluated
            .sorted { lhs, rhs in
                if isLowerPriority(lhs: lhs, rhs: rhs) {
                    return false
                }
                if isLowerPriority(lhs: rhs, rhs: lhs) {
                    return true
                }
                return lhs.index < rhs.index
            }
            .map(\.index)
    }
}

private extension HostWebAreaRouteSelector {
    struct EvaluatedCandidate {
        let index: Int
        let signal: HostRouteSignal?
        let matchesWindowFrame: Bool
        let isSubpanelFrame: Bool
        let matchesHostTitle: Bool
        let hasChildren: Bool
        let hasAntigravityQueryHint: Bool
        let isIPv4Loopback: Bool
        let areaRounded: Int

        var isConfirmedPrimaryHost: Bool {
            matchesWindowFrame || matchesHostTitle
        }

        var isConversationSignal: Bool {
            if case .conversation = signal {
                return true
            }
            return false
        }
    }

    static func evaluate(
        candidate: HostWebAreaRouteCandidate,
        index: Int,
        signal: HostRouteSignal?,
        windowFrameQuartz: CGRect?,
        windowTitle: String?
    ) -> EvaluatedCandidate {
        let frameMatch = checkFrameMatch(candidateFrame: candidate.frameQuartz, windowFrame: windowFrameQuartz)
        let subpanel = checkSubpanelFrame(candidateFrame: candidate.frameQuartz, windowFrame: windowFrameQuartz)
        let titleMatch = checkHostTitleMatch(candidateTitle: candidate.title, windowTitle: windowTitle)
        let components = URLComponents(string: candidate.url.trimmingCharacters(in: .whitespacesAndNewlines))
        let hasQueryHint = components?.queryItems?.contains { item in
            antigravityQueryKeys.contains(item.name.lowercased())
        } ?? false
        let isIPv4 = components?.host?.lowercased() == "127.0.0.1"
        let areaRounded: Int = {
            guard let rect = candidate.frameQuartz, rect.width > 0, rect.height > 0 else { return 0 }
            let rawArea = (rect.width * rect.height).rounded()
            guard rawArea.isFinite else { return 0 }
            // Double(Int.max) 向上舍入为 2^63，必须使用严格小于判断避免 Int(...) 越界 trap
            if rawArea >= Double(Int.max) { return Int.max }
            return Int(rawArea)
        }()

        return EvaluatedCandidate(
            index: index,
            signal: signal,
            matchesWindowFrame: frameMatch,
            isSubpanelFrame: subpanel,
            matchesHostTitle: titleMatch,
            hasChildren: candidate.hasChildren,
            hasAntigravityQueryHint: hasQueryHint,
            isIPv4Loopback: isIPv4,
            areaRounded: areaRounded
        )
    }

    static func isLowerPriority(lhs: EvaluatedCandidate, rhs: EvaluatedCandidate) -> Bool {
        if lhs.isConfirmedPrimaryHost != rhs.isConfirmedPrimaryHost {
            return !lhs.isConfirmedPrimaryHost
        }
        if lhs.hasChildren != rhs.hasChildren {
            return !lhs.hasChildren
        }
        if lhs.matchesHostTitle != rhs.matchesHostTitle {
            return !lhs.matchesHostTitle
        }
        if lhs.matchesWindowFrame != rhs.matchesWindowFrame {
            return !lhs.matchesWindowFrame
        }
        if lhs.isConversationSignal != rhs.isConversationSignal {
            return !lhs.isConversationSignal
        }
        if lhs.hasAntigravityQueryHint != rhs.hasAntigravityQueryHint {
            return !lhs.hasAntigravityQueryHint
        }
        if lhs.areaRounded != rhs.areaRounded {
            return lhs.areaRounded < rhs.areaRounded
        }
        if lhs.isIPv4Loopback != rhs.isIPv4Loopback {
            return !lhs.isIPv4Loopback
        }
        return false
    }

    static func checkFrameMatch(candidateFrame: CGRect?, windowFrame: CGRect?) -> Bool {
        guard let candidateFrame,
              let windowFrame,
              candidateFrame.width.isFinite,
              candidateFrame.height.isFinite,
              windowFrame.width.isFinite,
              windowFrame.height.isFinite,
              candidateFrame.width > 0,
              candidateFrame.height > 0,
              windowFrame.width > 0,
              windowFrame.height > 0 else {
            return false
        }
        let widthRatio = candidateFrame.width / windowFrame.width
        let heightRatio = candidateFrame.height / windowFrame.height
        return widthRatio >= fullWindowRatioThreshold && heightRatio >= fullWindowRatioThreshold
    }

    static func checkSubpanelFrame(candidateFrame: CGRect?, windowFrame: CGRect?) -> Bool {
        guard let candidateFrame,
              let windowFrame,
              candidateFrame.width > 0,
              candidateFrame.height > 0,
              windowFrame.width > 0,
              windowFrame.height > 0 else {
            return false
        }
        let widthRatio = candidateFrame.width / windowFrame.width
        let heightRatio = candidateFrame.height / windowFrame.height
        return widthRatio < subpanelRatioThreshold || heightRatio < subpanelRatioThreshold
    }

    static func checkHostTitleMatch(candidateTitle: String?, windowTitle: String?) -> Bool {
        let normalizedCandidate = normalizeTitle(candidateTitle)
        guard !normalizedCandidate.isEmpty else { return false }

        if normalizedCandidate == "antigravity"
            || normalizedCandidate.hasSuffix(" - antigravity")
            || normalizedCandidate.hasSuffix(" — antigravity") {
            return true
        }

        let trimmedWindowTitle = stripTrailingEllipsis(normalizeTitle(windowTitle))
        guard trimmedWindowTitle.count >= minTitleMatchLength,
              normalizedCandidate.count >= minTitleMatchLength else {
            return false
        }
        return normalizedCandidate == trimmedWindowTitle
            || normalizedCandidate.hasPrefix(trimmedWindowTitle)
    }

    static func normalizeTitle(_ raw: String?) -> String {
        raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    }

    static func stripTrailingEllipsis(_ title: String) -> String {
        var result = title
        while result.hasSuffix("...") || result.hasSuffix("…") {
            if result.hasSuffix("...") {
                result.removeLast(3)
            } else {
                result.removeLast()
            }
            result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }
}
