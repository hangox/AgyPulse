@testable import AgyPulseCore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class CornerPetCustomSkinLoaderTests: XCTestCase {
    private var tempRootDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-corner-skin-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRootDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRootDir, FileManager.default.fileExists(atPath: tempRootDir.path) {
            try? FileManager.default.removeItem(at: tempRootDir)
        }
        try super.tearDownWithError()
    }

    func testTier1ZeroJSONLoadsBodyPNGAndEstimatesBottomLedge() throws {
        let skinDir = tempRootDir.appendingPathComponent("lazy-shiba", isDirectory: true)
        try FileManager.default.createDirectory(at: skinDir, withIntermediateDirectories: true)
        let bodyURL = skinDir.appendingPathComponent("body.png")
        try writeTestPNG(to: bodyURL, width: 768, height: 512, opaqueMaxRatioY: 0.90)

        let result = CornerPetCustomSkinLoader.scan(rootDirectoryURL: tempRootDir)
        XCTAssertTrue(result.issues.isEmpty, "零配置合法目录不应报错: \(result.issues)")
        XCTAssertEqual(result.entries.count, 1)

        let entry = try XCTUnwrap(result.entries.first)
        XCTAssertEqual(entry.spec.id, "lazy-shiba")
        XCTAssertTrue(entry.spec.isCustomSkin)
        XCTAssertFalse(entry.spec.isLiveEyesEnabled)
        XCTAssertEqual(entry.spec.baseWidthPt, 180, accuracy: 0.5)
        XCTAssertEqual(entry.spec.baseHeightPt, 120, accuracy: 0.5)
        XCTAssertEqual(entry.spec.pawAnchorNormalizedY, 0.90, accuracy: 0.03)
    }

    func testTier2MinimalManifestAutoDetectsSidePeekAndDisablesMisalignedLiveEyes() throws {
        let skinDir = tempRootDir.appendingPathComponent("cream-ragdoll", isDirectory: true)
        let sideDir = skinDir.appendingPathComponent("side-peek", isDirectory: true)
        try FileManager.default.createDirectory(at: sideDir, withIntermediateDirectories: true)
        try writeTestPNG(to: skinDir.appendingPathComponent("body.png"), width: 768, height: 512)
        try writeTestPNG(to: sideDir.appendingPathComponent("body.png"), width: 512, height: 512)

        let json = """
        {
          "schemaVersion": 1,
          "displayNameZh": "奶油布偶",
          "displayNameEn": "Cream Ragdoll",
          "eyeStyle": "feline",
          "bodyImage": "body.png"
        }
        """
        try json.write(to: skinDir.appendingPathComponent("skin.json"), atomically: true, encoding: .utf8)

        let result = CornerPetCustomSkinLoader.scan(rootDirectoryURL: tempRootDir)
        XCTAssertTrue(result.issues.isEmpty)
        let entry = try XCTUnwrap(result.entries.first)
        XCTAssertEqual(entry.spec.displayNameZh, "奶油布偶")
        XCTAssertEqual(entry.spec.eyeStyle, .feline)
        XCTAssertFalse(entry.spec.isLiveEyesEnabled)
        let sidePeek = try XCTUnwrap(entry.spec.sidePeek)
        XCTAssertEqual(sidePeek.image, "side-peek/body.png")
        XCTAssertFalse(sidePeek.isLiveEyesEnabled)
    }

    func testTier3FullLayeredRigManifestPreservesHeterochromiaAndLiveEyes() throws {
        let skinDir = tempRootDir.appendingPathComponent("odd-eye-cat", isDirectory: true)
        try writeTier3SampleAssetsAndJSON(in: skinDir)

        let result = CornerPetCustomSkinLoader.scan(rootDirectoryURL: tempRootDir)
        XCTAssertTrue(result.issues.isEmpty, "Tier 3 不应报错: \(result.issues)")
        let entry = try XCTUnwrap(result.entries.first)
        XCTAssertTrue(entry.spec.isLiveEyesEnabled)
        XCTAssertNotNil(entry.spec.layeredRig)
        XCTAssertEqual(entry.spec.eyes.right.irisRingColorHex, "#3B82F6")
        XCTAssertFalse(entry.spec.sidePeek?.isLiveEyesEnabled ?? true)
    }

    func testSecurityGuardsIsolateInvalidSkinsAndRejectTraversal() throws {
        // 1. 合法皮肤（验证隔离性）
        let goodDir = tempRootDir.appendingPathComponent("good-shiba", isDirectory: true)
        try FileManager.default.createDirectory(at: goodDir, withIntermediateDirectories: true)
        try writeTestPNG(to: goodDir.appendingPathComponent("body.png"), width: 320, height: 220)

        // 2. 与内置重名
        let builtInDir = tempRootDir.appendingPathComponent("samoyed-smile", isDirectory: true)
        try FileManager.default.createDirectory(at: builtInDir, withIntermediateDirectories: true)
        try writeTestPNG(to: builtInDir.appendingPathComponent("body.png"), width: 320, height: 220)

        // 3. 路径穿越配置
        let escapeDir = tempRootDir.appendingPathComponent("evil-escape", isDirectory: true)
        try FileManager.default.createDirectory(at: escapeDir, withIntermediateDirectories: true)
        try "{\"bodyImage\":\"../good-shiba/body.png\"}".write(
            to: escapeDir.appendingPathComponent("skin.json"),
            atomically: true,
            encoding: .utf8
        )

        // 4. 损坏 JSON
        let brokenDir = tempRootDir.appendingPathComponent("broken-json", isDirectory: true)
        try FileManager.default.createDirectory(at: brokenDir, withIntermediateDirectories: true)
        try "{bad json".write(to: brokenDir.appendingPathComponent("skin.json"), atomically: true, encoding: .utf8)

        // 5. 符号链接文件逃逸拦截
        let outsideFile = tempRootDir.appendingPathComponent("outside.png")
        try writeTestPNG(to: outsideFile, width: 128, height: 128)
        let symSkinDir = tempRootDir.appendingPathComponent("symlink-pet", isDirectory: true)
        try FileManager.default.createDirectory(at: symSkinDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: symSkinDir.appendingPathComponent("body.png"),
            withDestinationURL: outsideFile
        )

        let result = CornerPetCustomSkinLoader.scan(
            rootDirectoryURL: tempRootDir,
            builtInIDs: ["golden-cat", "samoyed-smile"]
        )
        XCTAssertEqual(result.entries.map(\.spec.id), ["good-shiba"])
        XCTAssertEqual(result.issues.map(\.folderName).sorted(), ["broken-json", "evil-escape", "samoyed-smile", "symlink-pet"])
    }

    func testQuickCreateExportTemplateTrashAndTemplatesValidity() throws {
        let srcBody = tempRootDir.appendingPathComponent("src_body.png")
        let srcSide = tempRootDir.appendingPathComponent("src_side.png")
        try writeTestPNG(to: srcBody, width: 768, height: 512)
        try writeTestPNG(to: srcSide, width: 512, height: 512)

        let slug = CornerPetCustomSkinLoader.slugifySkinId(from: "招财柴犬!", existingIds: ["custom-pet"])
        XCTAssertEqual(slug, "custom-pet-2")

        let created = try CornerPetCustomSkinLoader.createQuickSkin(
            CustomCornerPetQuickCreateRequest(
                skinId: "lucky-shiba",
                displayNameZh: "招财柴犬",
                displayNameEn: "Lucky Shiba",
                eyeStyle: .canine,
                bodyImageSourceURL: srcBody,
                sidePeekImageSourceURL: srcSide
            ),
            rootDirectoryURL: tempRootDir
        )
        XCTAssertEqual(created.spec.id, "lucky-shiba")
        XCTAssertFalse(created.spec.isLiveEyesEnabled)
        XCTAssertNotNil(created.spec.sidePeek)

        let templateDir = try CornerPetCustomSkinLoader.exportStarterTemplate(
            referenceBodyImageURL: srcBody,
            rootDirectoryURL: tempRootDir,
            guideFileURL: tempRootDir.appendingPathComponent("GUIDE.md")
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: templateDir.appendingPathComponent("skin.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempRootDir.appendingPathComponent("GUIDE.md").path))

        try CornerPetCustomSkinLoader.trashSkin(skinId: "lucky-shiba", rootDirectoryURL: tempRootDir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: created.directoryURL.path))

        // 验证模板自带的 JSON 示例可被合法解码
        for sample in [CornerPetCustomSkinTemplates.minimalSkinJSONSample, CornerPetCustomSkinTemplates.dualModeSkinJSONSample] {
            let decoded = try JSONDecoder().decode(CustomCornerPetManifestFile.self, from: Data(sample.utf8))
            XCTAssertEqual(decoded.liveEyesEnabled, false)
        }
        XCTAssertTrue(CornerPetCustomSkinTemplates.imageGenerationAIPrompt().contains("768 × 512"))
        XCTAssertTrue(CornerPetCustomSkinTemplates.agentFullBuildAIPrompt().contains("~/.config/agypulse/corner-pets/"))
    }

    private func writeTier3SampleAssetsAndJSON(in skinDir: URL) throws {
        try FileManager.default.createDirectory(at: skinDir.appendingPathComponent("rig-layers"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: skinDir.appendingPathComponent("side-peek"), withIntermediateDirectories: true)
        let rels = [
            "body.png",
            "rig-layers/base-head-body.png",
            "rig-layers/ear-left.png",
            "rig-layers/ear-right.png",
            "rig-layers/paw-left.png",
            "rig-layers/paw-right.png",
            "side-peek/body.png",
        ]
        for rel in rels {
            try writeTestPNG(to: skinDir.appendingPathComponent(rel), width: 256, height: 256)
        }
        let json = """
        {
          "schemaVersion": 3,
          "displayNameZh": "异瞳白猫",
          "displayNameEn": "Odd-Eye Cat",
          "eyeStyle": "feline",
          "bodyImage": "body.png",
          "eyes": {
            "left": { "centerX": 0.42, "centerY": 0.35, "radiusX": 0.04, "radiusY": 0.05 },
            "right": { "centerX": 0.58, "centerY": 0.35, "radiusX": 0.04, "radiusY": 0.05, "irisRingColorHex": "#3B82F6" },
            "maxOffsetRatio": 0.24,
            "pupilColorHex": "#14100E",
            "irisRingColorHex": "#EAB308",
            "highlightColorHex": "#FFFFFF",
            "eyelidColorHex": "#F3F4F6"
          },
          "layeredRig": {
            "baseHeadBodyImage": "rig-layers/base-head-body.png",
            "earLeftImage": "rig-layers/ear-left.png",
            "earRightImage": "rig-layers/ear-right.png",
            "earLeftPivot": { "x": 0.33, "y": 0.22 },
            "earRightPivot": { "x": 0.67, "y": 0.22 },
            "pawLeftImage": "rig-layers/paw-left.png",
            "pawRightImage": "rig-layers/paw-right.png",
            "pawLeftPivot": { "x": 0.38, "y": 0.86 },
            "pawRightPivot": { "x": 0.62, "y": 0.86 }
          },
          "sidePeek": { "image": "side-peek/body.png", "liveEyesEnabled": false }
        }
        """
        try json.write(to: skinDir.appendingPathComponent("skin.json"), atomically: true, encoding: .utf8)
    }

    private func writeTestPNG(
        to url: URL,
        width: Int,
        height: Int,
        opaqueMaxRatioY: Double = 0.92
    ) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw NSError(domain: "TestPNG", code: 1)
        }
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        // CGContext 原点在左下角，顶部占 opaqueMaxRatioY => 底部留空 (1 - opaqueMaxRatioY) * height
        let bottomEmpty = CGFloat(1.0 - opaqueMaxRatioY) * CGFloat(height)
        ctx.setFillColor(CGColor(red: 0.92, green: 0.58, blue: 0.24, alpha: 1.0))
        ctx.fill(CGRect(x: CGFloat(width) * 0.25, y: bottomEmpty, width: CGFloat(width) * 0.5, height: CGFloat(height) * 0.65))

        guard let cgImage = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "TestPNG", code: 2)
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}
