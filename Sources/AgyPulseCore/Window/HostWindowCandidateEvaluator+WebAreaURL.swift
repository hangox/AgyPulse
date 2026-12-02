import Foundation

/// 非宿主兜底 WebArea 协议过滤扩展（排除 MCP App 沙箱与空白占位页）
extension HostWindowCandidateEvaluator {
    private static let ignoredNonHostWebAreaSchemes = [
        "agy-mcp-app://",
        "data:",
        "about:",
    ]

    /// 判断 AXWebArea URL 是否属于应直接跳过的非主宿主协议（如 2.37+ `agy-mcp-app://`、空白 `data:`/`about:`）
    public static func isIgnoredNonHostWebAreaURL(_ urlText: String) -> Bool {
        let lower = urlText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ignoredNonHostWebAreaSchemes.contains { lower.hasPrefix($0) }
    }
}
