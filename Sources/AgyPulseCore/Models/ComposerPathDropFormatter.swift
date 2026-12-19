import Foundation

/// 输入框状态条接收到的单个拖拽或剪贴板条目（仅持有路径与轻量元信息，绝不读取文件字节）
public enum ComposerDroppedItem: Equatable, Sendable {
    case localPath(path: String, isDirectory: Bool, isPackage: Bool, fileSizeBytes: Int64?)
    case remoteURL(String)

    /// 供预览卡片与确认提示展示的短名称
    public var displayName: String {
        switch self {
        case let .localPath(path, isDirectory, isPackage, _):
            let trimmed = ComposerPathDropFormatter.trimmingTrailingSlashes(from: path)
            guard trimmed != "/" else { return "/" }
            let last = (trimmed as NSString).lastPathComponent
            let baseName = last.isEmpty ? trimmed : last
            return (isDirectory && !isPackage) ? "\(baseName)/" : baseName
        case let .remoteURL(raw):
            guard let url = URL(string: raw), let host = url.host, !host.isEmpty else {
                return raw
            }
            return host
        }
    }

    /// 本地普通文件字节数（目录与远端链接返回 nil）
    public var fileSizeBytes: Int64? {
        guard case let .localPath(_, isDirectory, isPackage, bytes) = self,
              !isDirectory || isPackage else {
            return nil
        }
        return bytes
    }
}

/// 状态条接收拖拽悬停时的摘要文案模型
public struct ComposerDropPreviewSummary: Equatable, Sendable {
    public let primaryLabel: String
    public let detailLabel: String?
    public let itemCount: Int
    public let isImagePreview: Bool

    public init(
        primaryLabel: String,
        detailLabel: String?,
        itemCount: Int,
        isImagePreview: Bool = false
    ) {
        self.primaryLabel = primaryLabel
        self.detailLabel = detailLabel
        self.itemCount = itemCount
        self.isImagePreview = isImagePreview
    }
}

/// 状态条拖拽接收与写入确认交互态
public enum ComposerDropHoverState: Equatable, Sendable {
    case inactive
    case hovering(ComposerDropPreviewSummary)
    case nativePassthroughHint(String)
    case confirmed(String)

    public var isActive: Bool {
        if case .inactive = self { return false }
        return true
    }
}

/// Antigravity 输入框状态条零拷贝路径解析、引号转义、换行排版与提示文案纯函数工具集
public enum ComposerPathDropFormatter {
    /// 安全解析本地 file:// URL（自动无 UI 解引用 Finder 替身，仅读轻量 stat 元信息）
    public static func resolveFileURL(_ url: URL) -> ComposerDroppedItem? {
        guard url.isFileURL else { return nil }
        let resolvedURL = (try? URL(
            resolvingAliasFileAt: url,
            options: [.withoutUI, .withoutMounting]
        )) ?? url.standardizedFileURL

        let values = try? resolvedURL.resourceValues(forKeys: [
            .isDirectoryKey,
            .isPackageKey,
            .fileSizeKey,
            .totalFileAllocatedSizeKey,
        ])
        let isDirectory = values?.isDirectory ?? false
        let isPackage = values?.isPackage ?? false
        let sizeBytes = resolvedSizeBytes(from: values, isDirectory: isDirectory, isPackage: isPackage)
        let normalizedPath = normalizeLocalPath(
            resolvedURL.path(percentEncoded: false),
            isDirectory: isDirectory,
            isPackage: isPackage
        )
        guard !normalizedPath.isEmpty else { return nil }
        return .localPath(
            path: normalizedPath,
            isDirectory: isDirectory,
            isPackage: isPackage,
            fileSizeBytes: sizeBytes
        )
    }

    /// 解析浏览器拖入的 http/https 链接（忽略非网页协议与空链接）
    public static func resolveRemoteURL(_ url: URL) -> ComposerDroppedItem? {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        let raw = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return .remoteURL(raw)
    }

    /// 格式化单个路径条目（绝不添加 @ 前缀或反引号包裹，防止触发宿主 @ 弹窗或 inline-code 光标锁死）
    public static func formatSingleItem(_ item: ComposerDroppedItem) -> String {
        switch item {
        case let .localPath(rawPath, isDirectory, isPackage, _):
            let path = normalizeLocalPath(rawPath, isDirectory: isDirectory, isPackage: isPackage)
            guard needsDoubleQuotes(path) else { return path }
            let escaped = path
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        case let .remoteURL(raw):
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// 生成光标处无损插入文本：保序去重；单项目同行空格衔接，多项目逐行换行排列
    public static func formatInsertionPayload(
        items: [ComposerDroppedItem],
        textBeforeCursor: String,
        textAfterCursor: String
    ) -> String {
        let entries = deduplicatedFormattedEntries(from: items)
        guard !entries.isEmpty else { return "" }

        if entries.count == 1 {
            let leading = needsSingleLeadingSpace(before: textBeforeCursor) ? " " : ""
            let trailing = needsSingleTrailingSpace(after: textAfterCursor) ? " " : ""
            return "\(leading)\(entries[0])\(trailing)"
        }

        let leading = (!textBeforeCursor.isEmpty && !textBeforeCursor.hasSuffix("\n")) ? "\n" : ""
        let trailing = textAfterCursor.hasPrefix("\n") ? "" : "\n"
        return "\(leading)\(entries.joined(separator: "\n"))\(trailing)"
    }

    /// 生成拖拽悬停时状态条内部展示的摘要信息
    public static func makeHoverPreviewSummary(for items: [ComposerDroppedItem]) -> ComposerDropPreviewSummary {
        let count = items.count
        guard let first = items.first else {
            return ComposerDropPreviewSummary(
                primaryLabel: L10n.tr("松手填入路径", en: "Drop to Insert Path"),
                detailLabel: nil,
                itemCount: 0
            )
        }
        if count == 1 {
            let detail: String
            if let bytes = first.fileSizeBytes, bytes >= 0 {
                detail = "\(first.displayName) · \(formatByteCount(bytes))"
            } else {
                detail = first.displayName
            }
            return ComposerDropPreviewSummary(
                primaryLabel: L10n.tr("松手填入路径", en: "Drop to Insert Path"),
                detailLabel: detail,
                itemCount: 1
            )
        }
        return ComposerDropPreviewSummary(
            primaryLabel: L10n.tr("松手填入 \(count) 个路径", en: "Drop to Insert \(count) Paths"),
            detailLabel: "\(first.displayName) …",
            itemCount: count
        )
    }

    /// 生成成功写入后的短确认提示文案
    public static func makeConfirmedText(for items: [ComposerDroppedItem]) -> String {
        guard let first = items.first else {
            return L10n.tr("已填入路径", en: "Path Inserted")
        }
        if items.count == 1 {
            return L10n.tr("已填入路径 · \(first.displayName)", en: "Inserted · \(first.displayName)")
        }
        return L10n.tr("已填入 \(items.count) 个路径", en: "Inserted \(items.count) Paths")
    }

    /// 生成状态条右键菜单「粘贴剪贴板路径」动态标题
    public static func makeClipboardMenuTitle(for items: [ComposerDroppedItem]) -> String {
        if items.count <= 1 {
            return L10n.tr("粘贴剪贴板文件路径", en: "Paste File Path from Clipboard")
        }
        return L10n.tr(
            "粘贴剪贴板文件路径（\(items.count) 个项目）",
            en: "Paste File Paths from Clipboard (\(items.count) items)"
        )
    }

    /// 将字节数格式化为简洁人类可读体积（KB / MB / GB）
    public static func formatByteCount(_ bytes: Int64) -> String {
        let clamped = max(0, bytes)
        if clamped < 1_024 {
            return "\(clamped) B"
        }
        let kb = Double(clamped) / 1_024.0
        if kb < 1_024 {
            return kb < 10 ? String(format: "%.1f KB", kb) : String(format: "%.0f KB", kb)
        }
        let mb = kb / 1_024.0
        if mb < 1_024 {
            return mb < 10 ? String(format: "%.1f MB", mb) : String(format: "%.0f MB", mb)
        }
        let gb = mb / 1_024.0
        return gb < 10 ? String(format: "%.2f GB", gb) : String(format: "%.1f GB", gb)
    }

    /// 去除路径末尾多余斜杠（保留根目录 "/"）
    public static func trimmingTrailingSlashes(from path: String) -> String {
        var result = path
        while result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    private static func normalizeLocalPath(_ rawPath: String, isDirectory: Bool, isPackage: Bool) -> String {
        guard !rawPath.isEmpty else { return "" }
        let trimmed = trimmingTrailingSlashes(from: rawPath)
        if isDirectory && !isPackage && trimmed != "/" {
            return "\(trimmed)/"
        }
        return trimmed
    }

    private static func resolvedSizeBytes(
        from values: URLResourceValues?,
        isDirectory: Bool,
        isPackage: Bool
    ) -> Int64? {
        guard !isDirectory || isPackage else { return nil }
        if let fileSize = values?.fileSize {
            return Int64(fileSize)
        }
        if let allocated = values?.totalFileAllocatedSize {
            return Int64(allocated)
        }
        return nil
    }

    private static func needsDoubleQuotes(_ path: String) -> Bool {
        path.contains { char in
            char.isWhitespace || char == "\"" || char == "`"
        }
    }

    private static func deduplicatedFormattedEntries(from items: [ComposerDroppedItem]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(items.count)
        for item in items {
            let formatted = formatSingleItem(item)
            guard !formatted.isEmpty, seen.insert(formatted).inserted else { continue }
            result.append(formatted)
        }
        return result
    }

    private static func needsSingleLeadingSpace(before textBeforeCursor: String) -> Bool {
        guard let last = textBeforeCursor.last else { return false }
        return !last.isWhitespace
    }

    private static func needsSingleTrailingSpace(after textAfterCursor: String) -> Bool {
        guard let first = textAfterCursor.first else { return true }
        return !first.isWhitespace
    }
}
