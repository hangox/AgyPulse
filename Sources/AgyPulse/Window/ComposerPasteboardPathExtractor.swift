import AgyPulseCore
import AppKit
import Foundation

/// 系统拖拽与剪贴板本地文件路径 / 网页 URL 零阻塞提取器（绝不读取文件字节内容）
enum ComposerPasteboardPathExtractor {
    private static let remoteClipboardType = NSPasteboard.PasteboardType("com.apple.is-remote-clipboard")

    /// 快速判定剪贴板是否可能包含可投放的文件或网页链接（对 Universal Clipboard 远端剪贴板主动跳过防卡顿）
    static func hasPotentialDroppableTypes(
        in pasteboard: NSPasteboard,
        allowRemoteURLs: Bool = true
    ) -> Bool {
        guard let types = pasteboard.types, !types.isEmpty else { return false }
        if pasteboard == .general && types.contains(remoteClipboardType) {
            return false
        }
        if types.contains(.fileURL) {
            return true
        }
        return allowRemoteURLs && types.contains(.URL)
    }

    /// 从拖拽或通用剪贴板提取条目列表（按格式化结果保序去重，自动无 UI 解引用 Finder 替身）
    static func extractItems(
        from pasteboard: NSPasteboard,
        allowRemoteURLs: Bool = true
    ) -> [ComposerDroppedItem] {
        guard hasPotentialDroppableTypes(in: pasteboard, allowRemoteURLs: allowRemoteURLs) else {
            return []
        }

        var collected: [ComposerDroppedItem] = []
        if let pasteboardItems = pasteboard.pasteboardItems {
            for item in pasteboardItems {
                if let resolved = extractItem(from: item, allowRemoteURLs: allowRemoteURLs) {
                    collected.append(resolved)
                }
            }
        }

        let hasLocalFile = collected.contains {
            if case .localPath = $0 { return true }
            return false
        }
        if !hasLocalFile,
           let urls = pasteboard.readObjects(
               forClasses: [NSURL.self],
               options: [.urlReadingFileURLsOnly: true]
           ) as? [URL] {
            for url in urls {
                if let resolved = ComposerPathDropFormatter.resolveFileURL(url) {
                    collected.append(resolved)
                }
            }
        }
        return deduplicate(collected)
    }

    private static func extractItem(
        from item: NSPasteboardItem,
        allowRemoteURLs: Bool
    ) -> ComposerDroppedItem? {
        if let fileURLString = item.string(forType: .fileURL),
           let fileURL = URL(string: fileURLString),
           let resolved = ComposerPathDropFormatter.resolveFileURL(fileURL) {
            return resolved
        }
        guard allowRemoteURLs,
              let urlString = item.string(forType: .URL),
              let url = URL(string: urlString) else {
            return nil
        }
        return ComposerPathDropFormatter.resolveRemoteURL(url)
    }

    private static func deduplicate(_ items: [ComposerDroppedItem]) -> [ComposerDroppedItem] {
        var seen = Set<String>()
        var result: [ComposerDroppedItem] = []
        result.reserveCapacity(items.count)
        for item in items {
            let key = ComposerPathDropFormatter.formatSingleItem(item)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            result.append(item)
        }
        return result
    }
}
