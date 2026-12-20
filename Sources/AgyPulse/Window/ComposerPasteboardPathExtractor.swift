import AgyPulseCore
import AppKit

enum ComposerPasteboardPathExtractor {
    static let legacyFilenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    static let supportedDragTypes: [NSPasteboard.PasteboardType] = [.fileURL, .URL, legacyFilenamesType]

    static func extractItems(from board: NSPasteboard) -> [ComposerDroppedItem] {
        guard board.availableType(from: supportedDragTypes) != nil,
              board.types?.contains(NSPasteboard.PasteboardType("com.apple.is-remote-clipboard")) != true else { return [] }
        var urls = (board.pasteboardItems ?? []).compactMap { item in
            [NSPasteboard.PasteboardType.fileURL, .URL].lazy.compactMap { type in
                item.string(forType: type).flatMap { URL(string: $0) }
            }.first(where: \.isFileURL)
        }
        if urls.isEmpty, let paths = board.propertyList(forType: legacyFilenamesType) as? [String] {
            urls = paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) }
        }
        return resolve(urls)
    }

    static func resolve(_ urls: [URL]) -> [ComposerDroppedItem] {
        var seen = Set<String>()
        return urls.compactMap(ComposerPathDropFormatter.resolveFileURL).filter { seen.insert($0.path).inserted }
    }
}
