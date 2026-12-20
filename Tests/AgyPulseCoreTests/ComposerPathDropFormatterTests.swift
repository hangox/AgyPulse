import AgyPulseCore
import Foundation
import XCTest

final class ComposerPathDropFormatterTests: XCTestCase {
    func testHostCapabilityGating() {
        XCTAssertTrue(AntigravityPlatformDescriptor.shared.supportsComposerPathDrop)
        XCTAssertFalse(CodexPlatformDescriptor.shared.supportsComposerPathDrop)
    }

    func testSingleItemFormattingWithoutAtOrBackticks() {
        let plain = ComposerDroppedItem(
            path: "/Users/alex/Movies/demo.mov",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 428_000_000
        )
        let plainFormatted = ComposerPathDropFormatter.formatSingleItem(plain)
        XCTAssertEqual(plainFormatted, "/Users/alex/Movies/demo.mov")
        XCTAssertFalse(plainFormatted.hasPrefix("@"))
        XCTAssertFalse(plainFormatted.contains("`"))

        let chineseNoSpace = ComposerDroppedItem(
            path: "/Users/alex/文档/演示录像.mov",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 12_345
        )
        XCTAssertEqual(
            ComposerPathDropFormatter.formatSingleItem(chineseNoSpace),
            "/Users/alex/文档/演示录像.mov"
        )

        let spaced = ComposerDroppedItem(
            path: "/Users/alex/My Videos/screen \"rec\" `1`.mov",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 1_024
        )
        XCTAssertEqual(
            ComposerPathDropFormatter.formatSingleItem(spaced),
            "\"/Users/alex/My Videos/screen \\\"rec\\\" `1`.mov\""
        )

        let tabbed = ComposerDroppedItem(
            path: "/Users/alex/tmp/file\tname.txt",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 12
        )
        XCTAssertEqual(
            ComposerPathDropFormatter.formatSingleItem(tabbed),
            "\"/Users/alex/tmp/file\tname.txt\""
        )
    }

    func testDirectoryVsPackageTrailingSlash() {
        let normalDir = ComposerDroppedItem(
            path: "/Users/alex/Projects/raw_footage///",
            isDirectory: true,
            isPackage: false,
            fileSizeBytes: nil
        )
        XCTAssertEqual(
            ComposerPathDropFormatter.formatSingleItem(normalDir),
            "/Users/alex/Projects/raw_footage/"
        )
        XCTAssertEqual(normalDir.displayName, "raw_footage/")

        let rootDir = ComposerDroppedItem(
            path: "/",
            isDirectory: true,
            isPackage: false,
            fileSizeBytes: nil
        )
        XCTAssertEqual(ComposerPathDropFormatter.formatSingleItem(rootDir), "/")
        XCTAssertEqual(rootDir.displayName, "/")

        let appBundle = ComposerDroppedItem(
            path: "/Applications/Sample.app/",
            isDirectory: true,
            isPackage: true,
            fileSizeBytes: 1024
        )
        XCTAssertEqual(
            ComposerPathDropFormatter.formatSingleItem(appBundle),
            "/Applications/Sample.app"
        )
        XCTAssertEqual(appBundle.displayName, "Sample.app")
    }

    func testSingleItemSmartSpacing() {
        let item = ComposerDroppedItem(
            path: "/Users/alex/clip.mp4",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 512_000_000
        )

        XCTAssertEqual(
            ComposerPathDropFormatter.formatInsertionPayload(
                items: [item],
                textBeforeCursor: "",
                textAfterCursor: ""
            ),
            "/Users/alex/clip.mp4 "
        )
        XCTAssertEqual(
            ComposerPathDropFormatter.formatInsertionPayload(
                items: [item],
                textBeforeCursor: "帮我看下",
                textAfterCursor: "这段视频"
            ),
            " /Users/alex/clip.mp4 "
        )
        XCTAssertEqual(
            ComposerPathDropFormatter.formatInsertionPayload(
                items: [item],
                textBeforeCursor: "帮我看下 ",
                textAfterCursor: " 这段视频"
            ),
            "/Users/alex/clip.mp4"
        )
    }

    func testMultiItemNewlineLayoutAndDeduplication() {
        let first = ComposerDroppedItem(
            path: "/Users/alex/a.mov",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 100
        )
        let second = ComposerDroppedItem(
            path: "/Users/alex/My Folder",
            isDirectory: true,
            isPackage: false,
            fileSizeBytes: nil
        )
        let duplicate = ComposerDroppedItem(
            path: "/Users/alex/a.mov",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 100
        )

        let fromEmpty = ComposerPathDropFormatter.formatInsertionPayload(
            items: [first, second, duplicate],
            textBeforeCursor: "",
            textAfterCursor: ""
        )
        XCTAssertEqual(fromEmpty, "/Users/alex/a.mov\n\"/Users/alex/My Folder/\"\n")

        let afterText = ComposerPathDropFormatter.formatInsertionPayload(
            items: [first, second],
            textBeforeCursor: "请分析以下文件：",
            textAfterCursor: ""
        )
        XCTAssertEqual(afterText, "\n/Users/alex/a.mov\n\"/Users/alex/My Folder/\"\n")

        let betweenNewlines = ComposerPathDropFormatter.formatInsertionPayload(
            items: [first, second],
            textBeforeCursor: "清单:\n",
            textAfterCursor: "\n谢谢"
        )
        XCTAssertEqual(betweenNewlines, "/Users/alex/a.mov\n\"/Users/alex/My Folder/\"")
    }

    func testResolveFileURLHandlesFinderAlias() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-path-drop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let targetURL = tempDir.appendingPathComponent("real-video.mov")
        try Data("sample".utf8).write(to: targetURL)
        let bookmarkData = try targetURL.bookmarkData(
            options: [.suitableForBookmarkFile],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let aliasURL = tempDir.appendingPathComponent("video-alias")
        try URL.writeBookmarkData(bookmarkData, to: aliasURL)

        let resolved = ComposerPathDropFormatter.resolveFileURL(aliasURL)
        let item = try XCTUnwrap(resolved)
        XCTAssertEqual(
            URL(fileURLWithPath: item.path).resolvingSymlinksInPath().path,
            targetURL.resolvingSymlinksInPath().path
        )
        XCTAssertFalse(item.isDirectory)
        XCTAssertFalse(item.isPackage)
        XCTAssertEqual(item.fileSizeBytes, 6)
    }

    func testByteCountAndPreviewLabels() {
        XCTAssertEqual(ComposerPathDropFormatter.formatByteCount(512), "512 B")
        XCTAssertEqual(ComposerPathDropFormatter.formatByteCount(1_536), "1.5 KB")
        XCTAssertEqual(ComposerPathDropFormatter.formatByteCount(428 * 1_024 * 1_024), "428 MB")
        XCTAssertEqual(ComposerPathDropFormatter.formatByteCount(2_684_354_560), "2.50 GB")

        let video = ComposerDroppedItem(
            path: "/Users/alex/demo.mov",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 428 * 1_024 * 1_024
        )
        let folder = ComposerDroppedItem(
            path: "/Users/alex/raw",
            isDirectory: true,
            isPackage: false,
            fileSizeBytes: nil
        )

        let singleSummary = ComposerPathDropFormatter.makeHoverPreviewSummary(for: [video])
        XCTAssertEqual(singleSummary.itemCount, 1)
        XCTAssertEqual(singleSummary.detailLabel, "demo.mov · 428 MB")

        let multiSummary = ComposerPathDropFormatter.makeHoverPreviewSummary(for: [video, folder])
        XCTAssertEqual(multiSummary.itemCount, 2)
        XCTAssertTrue(multiSummary.primaryLabel.contains("2"))
        XCTAssertEqual(multiSummary.detailLabel, "demo.mov …")
    }

    func testLegacyDropKeyIsIgnored() throws {
        let data = Data(#"{"swapComposerAndStatusBarDrop":true,"showComposerStatusBar":false}"#.utf8)
        let prefs = try JSONDecoder().decode(DropletDisplayPreferences.self, from: data)
        XCTAssertFalse(prefs.showComposerStatusBar)
        let scoped = try JSONDecoder().decode(StatusBarHostPreferences.self, from: data)
        XCTAssertFalse(scoped.showComposerStatusBar)
        XCTAssertFalse(try XCTUnwrap(String(data: JSONEncoder().encode(prefs), encoding: .utf8)).contains("swapComposerAndStatusBarDrop"))
    }
}
