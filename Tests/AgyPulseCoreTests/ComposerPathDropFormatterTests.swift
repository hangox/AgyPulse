import AgyPulseCore
import Foundation
import XCTest

final class ComposerPathDropFormatterTests: XCTestCase {
    func testHostCapabilityGating() {
        XCTAssertTrue(AntigravityPlatformDescriptor.shared.supportsComposerPathDrop)
        XCTAssertFalse(CodexPlatformDescriptor.shared.supportsComposerPathDrop)
    }

    func testSingleItemFormattingWithoutAtOrBackticks() {
        let plain = ComposerDroppedItem.localPath(
            path: "/Users/alex/Movies/demo.mov",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 428_000_000
        )
        let plainFormatted = ComposerPathDropFormatter.formatSingleItem(plain)
        XCTAssertEqual(plainFormatted, "/Users/alex/Movies/demo.mov")
        XCTAssertFalse(plainFormatted.hasPrefix("@"))
        XCTAssertFalse(plainFormatted.contains("`"))

        let chineseNoSpace = ComposerDroppedItem.localPath(
            path: "/Users/alex/文档/演示录像.mov",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 12_345
        )
        XCTAssertEqual(
            ComposerPathDropFormatter.formatSingleItem(chineseNoSpace),
            "/Users/alex/文档/演示录像.mov"
        )

        let spaced = ComposerDroppedItem.localPath(
            path: "/Users/alex/My Videos/screen \"rec\" `1`.mov",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 1_024
        )
        XCTAssertEqual(
            ComposerPathDropFormatter.formatSingleItem(spaced),
            "\"/Users/alex/My Videos/screen \\\"rec\\\" `1`.mov\""
        )

        let tabbed = ComposerDroppedItem.localPath(
            path: "/Users/alex/tmp/file\tname.txt",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 12
        )
        XCTAssertEqual(
            ComposerPathDropFormatter.formatSingleItem(tabbed),
            "\"/Users/alex/tmp/file\tname.txt\""
        )

        let urlItem = ComposerDroppedItem.remoteURL("  https://example.com/docs?a=1  ")
        XCTAssertEqual(
            ComposerPathDropFormatter.formatSingleItem(urlItem),
            "https://example.com/docs?a=1"
        )
    }

    func testDirectoryVsPackageTrailingSlash() {
        let normalDir = ComposerDroppedItem.localPath(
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

        let rootDir = ComposerDroppedItem.localPath(
            path: "/",
            isDirectory: true,
            isPackage: false,
            fileSizeBytes: nil
        )
        XCTAssertEqual(ComposerPathDropFormatter.formatSingleItem(rootDir), "/")
        XCTAssertEqual(rootDir.displayName, "/")

        let appBundle = ComposerDroppedItem.localPath(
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
        let item = ComposerDroppedItem.localPath(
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
        let first = ComposerDroppedItem.localPath(
            path: "/Users/alex/a.mov",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 100
        )
        let second = ComposerDroppedItem.localPath(
            path: "/Users/alex/My Folder",
            isDirectory: true,
            isPackage: false,
            fileSizeBytes: nil
        )
        let duplicate = ComposerDroppedItem.localPath(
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
        guard case let .localPath(path, isDirectory, isPackage, fileSizeBytes) = resolved else {
            return XCTFail("替身文件应成功解析为 localPath")
        }
        XCTAssertEqual(
            URL(fileURLWithPath: path).resolvingSymlinksInPath().path,
            targetURL.resolvingSymlinksInPath().path
        )
        XCTAssertFalse(isDirectory)
        XCTAssertFalse(isPackage)
        XCTAssertEqual(fileSizeBytes, 6)
    }

    func testByteCountAndPreviewLabels() {
        XCTAssertEqual(ComposerPathDropFormatter.formatByteCount(512), "512 B")
        XCTAssertEqual(ComposerPathDropFormatter.formatByteCount(1_536), "1.5 KB")
        XCTAssertEqual(ComposerPathDropFormatter.formatByteCount(428 * 1_024 * 1_024), "428 MB")
        XCTAssertEqual(ComposerPathDropFormatter.formatByteCount(2_684_354_560), "2.50 GB")

        let video = ComposerDroppedItem.localPath(
            path: "/Users/alex/demo.mov",
            isDirectory: false,
            isPackage: false,
            fileSizeBytes: 428 * 1_024 * 1_024
        )
        let folder = ComposerDroppedItem.localPath(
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

        let confirmed = ComposerPathDropFormatter.makeConfirmedText(for: [video])
        XCTAssertTrue(confirmed.contains("demo.mov"))

        let menuSingle = ComposerPathDropFormatter.makeClipboardMenuTitle(for: [video])
        let menuMulti = ComposerPathDropFormatter.makeClipboardMenuTitle(for: [video, folder])
        XCTAssertFalse(menuSingle.isEmpty)
        XCTAssertTrue(menuMulti.contains("2"))
    }
}

extension ComposerPathDropFormatterTests {
    func testPathDropPreferenceDefaultsToOffAndDecodesLegacySafely() throws {
        XCTAssertFalse(DropletDisplayPreferences.defaultPreferences.swapComposerAndStatusBarDrop)
        let legacyJSON = Data("{\"showComposerStatusBar\":true}".utf8)
        let decoded = try JSONDecoder().decode(DropletDisplayPreferences.self, from: legacyJSON)
        XCTAssertFalse(decoded.swapComposerAndStatusBarDrop)

        var prefs = DropletDisplayPreferences.defaultPreferences
        prefs.updateStatusBar(for: .host(.antigravity)) { $0.swapComposerAndStatusBarDrop = true }
        XCTAssertTrue(prefs.resolvedStatusBarHostPreferences(for: .antigravity).swapComposerAndStatusBarDrop)
        XCTAssertFalse(prefs.resolvedStatusBarHostPreferences(for: .codex).swapComposerAndStatusBarDrop)
        XCTAssertFalse(prefs.swapComposerAndStatusBarDrop)

        let roundTripped = try JSONDecoder().decode(
            DropletDisplayPreferences.self,
            from: JSONEncoder().encode(prefs)
        )
        XCTAssertTrue(roundTripped.resolvedStatusBarHostPreferences(for: .antigravity).swapComposerAndStatusBarDrop)
        XCTAssertTrue(ComposerDropHoverState.nativePassthroughHint("原生").isActive)
        XCTAssertFalse(ComposerDropHoverState.inactive.isActive)
    }

    func testImageClassifierPreviewableAndOptionOverride() {
        let png = ComposerDroppedItem.localPath(
            path: "/Users/alex/shot.png", isDirectory: false, isPackage: false, fileSizeBytes: 512_000
        )
        let svg = ComposerDroppedItem.localPath(
            path: "/Users/alex/icon.SVG", isDirectory: false, isPackage: false, fileSizeBytes: 4_096
        )
        let previewPlan = ComposerDropImageClassifier.buildRoutingPlan(for: [png, svg])
        XCTAssertEqual(previewPlan.nativePreviewImagePaths, ["/Users/alex/shot.png", "/Users/alex/icon.SVG"])
        XCTAssertTrue(previewPlan.pathItems.isEmpty)
        XCTAssertTrue(previewPlan.isPureImagePreview)

        let previewSummary = ComposerDropImageClassifier.makeHoverPreviewSummary(
            for: previewPlan, sourceItems: [png, svg]
        )
        XCTAssertTrue(previewSummary.isImagePreview)
        XCTAssertEqual(previewSummary.itemCount, 2)

        let forcedPlan = ComposerDropImageClassifier.buildRoutingPlan(
            for: [png, svg], forcePathOnly: true
        )
        XCTAssertTrue(forcedPlan.nativePreviewImagePaths.isEmpty)
        XCTAssertEqual(forcedPlan.pathItems.count, 2)

        let forcedSummary = ComposerDropImageClassifier.makeHoverPreviewSummary(
            for: forcedPlan, sourceItems: [png, svg]
        )
        XCTAssertFalse(forcedSummary.isImagePreview)
    }

    func testImageClassifierLimitsUnsupportedFormatsAndMixedDrop() {
        let sixPngs = (1 ... 6).map { idx in
            ComposerDroppedItem.localPath(
                path: "/Users/alex/img\(idx).png", isDirectory: false, isPackage: false, fileSizeBytes: 100_000
            )
        }
        let overCountPlan = ComposerDropImageClassifier.buildRoutingPlan(for: sixPngs)
        XCTAssertTrue(overCountPlan.nativePreviewImagePaths.isEmpty)
        XCTAssertEqual(overCountPlan.pathItems.count, 6)

        let largePng1 = ComposerDroppedItem.localPath(
            path: "/Users/alex/a.png", isDirectory: false, isPackage: false, fileSizeBytes: 12 * 1_024 * 1_024
        )
        let largePng2 = ComposerDroppedItem.localPath(
            path: "/Users/alex/b.png", isDirectory: false, isPackage: false, fileSizeBytes: 12 * 1_024 * 1_024
        )
        let overSizePlan = ComposerDropImageClassifier.buildRoutingPlan(for: [largePng1, largePng2])
        XCTAssertTrue(overSizePlan.nativePreviewImagePaths.isEmpty)
        XCTAssertEqual(overSizePlan.pathItems.count, 2)

        let heic = ComposerDroppedItem.localPath(
            path: "/Users/alex/photo.heic", isDirectory: false, isPackage: false, fileSizeBytes: 1_000_000
        )
        let tiff = ComposerDroppedItem.localPath(
            path: "/Users/alex/raw.tiff", isDirectory: false, isPackage: false, fileSizeBytes: 1_000_000
        )
        let psd = ComposerDroppedItem.localPath(
            path: "/Users/alex/design.psd", isDirectory: false, isPackage: false, fileSizeBytes: 1_000_000
        )
        let smallPng = ComposerDroppedItem.localPath(
            path: "/Users/alex/ok.jpg", isDirectory: false, isPackage: false, fileSizeBytes: 200_000
        )
        let bigMov = ComposerDroppedItem.localPath(
            path: "/Users/alex/demo.mov", isDirectory: false, isPackage: false, fileSizeBytes: 400_000_000
        )
        let folder = ComposerDroppedItem.localPath(
            path: "/Users/alex/assets", isDirectory: true, isPackage: false, fileSizeBytes: nil
        )

        let mixedPlan = ComposerDropImageClassifier.buildRoutingPlan(
            for: [heic, tiff, psd, smallPng, bigMov, folder]
        )
        XCTAssertEqual(mixedPlan.nativePreviewImagePaths, ["/Users/alex/ok.jpg"])
        XCTAssertEqual(mixedPlan.pathItems.count, 5)

        let mixedSummary = ComposerDropImageClassifier.makeHoverPreviewSummary(
            for: mixedPlan, sourceItems: [heic, tiff, psd, smallPng, bigMov, folder]
        )
        XCTAssertTrue(mixedSummary.isImagePreview)
        XCTAssertTrue(mixedSummary.primaryLabel.contains("1"))
        XCTAssertTrue(mixedSummary.primaryLabel.contains("5"))
    }
}
