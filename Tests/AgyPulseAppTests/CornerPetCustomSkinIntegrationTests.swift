@testable import AgyPulse
import AgyPulseCore
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

@MainActor
final class CornerPetCustomSkinIntegrationTests: XCTestCase {
    private var tempRootDir: URL!

    override func setUp() async throws {
        try await super.setUp()
        tempRootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-corner-app-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRootDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let tempRootDir, FileManager.default.fileExists(atPath: tempRootDir.path) {
            try? FileManager.default.removeItem(at: tempRootDir)
        }
        try await super.tearDown()
    }

    func testAssetLoaderAndStageViewRenderCustomSkinWithoutMisalignedLiveEyes() throws {
        let bodySrc = tempRootDir.appendingPathComponent("body.png")
        let sideSrc = tempRootDir.appendingPathComponent("side.png")
        try writeSolidPNG(to: bodySrc, width: 768, height: 512)
        try writeSolidPNG(to: sideSrc, width: 512, height: 512)

        let entry = try CornerPetCustomSkinLoader.createQuickSkin(
            CustomCornerPetQuickCreateRequest(
                skinId: "qa-shiba",
                displayNameZh: "测试柴犬",
                displayNameEn: "QA Shiba",
                eyeStyle: .canine,
                bodyImageSourceURL: bodySrc,
                sidePeekImageSourceURL: sideSrc
            ),
            rootDirectoryURL: tempRootDir
        )

        let loader = CornerPetAssetLoader()
        loader.updateCustomEntries([entry])

        let manifest = loader.loadManifest()
        XCTAssertTrue(manifest.pets.contains(where: { $0.id == "qa-shiba" && $0.isCustomSkin }))

        let kind = try XCTUnwrap(CornerPetKind(rawValue: "qa-shiba"))
        let visual = loader.loadVisual(for: kind)
        XCTAssertFalse(visual.isUsingFallbackArtwork)
        XCTAssertEqual(visual.bodyCGImage.width, 768)
        XCTAssertEqual(visual.sidePeekImage?.width, 512)
        XCTAssertFalse(visual.spec.isLiveEyesEnabled)

        let stageView = CornerPetStageView(frame: CGRect(x: 0, y: 0, width: 180, height: 120), visual: visual)
        stageView.setResolvedDockEdge(.topRight)

        var snap = CornerPetRenderSnapshot.initial
        snap.eyelidClosure = 0.85
        snap.isHappySquint = true
        stageView.applyRenderSnapshot(snap)
        XCTAssertTrue(stageView.layerRig.leftEye.containerLayer.isHidden)
        XCTAssertTrue(stageView.layerRig.rightEye.containerLayer.isHidden)
        XCTAssertEqual(stageView.layerRig.leftEye.eyelidOuterLayer.opacity, 0, accuracy: 0.001)

        // 切至左侧外沿停靠，验证专属侧探生效且同样保持原生眼睛不被活眼遮盖
        stageView.frame = CGRect(x: 0, y: 0, width: 144, height: 144)
        stageView.setResolvedDockEdge(.leftEdge)
        stageView.applyRenderSnapshot(snap)
        XCTAssertTrue(stageView.isUsingDedicatedSidePeek)
        XCTAssertTrue(stageView.layerRig.leftEye.containerLayer.isHidden)
        XCTAssertTrue(stageView.layerRig.rightEye.containerLayer.isHidden)
        XCTAssertEqual(stageView.layerRig.leftEye.eyelidOuterLayer.opacity, 0, accuracy: 0.001)
    }

    func testPanelControllerReloadCurrentPetVisualUpdatesSpecOnHotReload() throws {
        let bodySrc = tempRootDir.appendingPathComponent("body.png")
        try writeSolidPNG(to: bodySrc, width: 768, height: 512)
        let entry1 = try CornerPetCustomSkinLoader.createQuickSkin(
            CustomCornerPetQuickCreateRequest(
                skinId: "hot-cat",
                displayNameZh: "热更猫初版",
                displayNameEn: "Hot Cat v1",
                eyeStyle: .feline,
                bodyImageSourceURL: bodySrc
            ),
            rootDirectoryURL: tempRootDir
        )

        let loader = CornerPetAssetLoader()
        loader.updateCustomEntries([entry1])
        let prefs = CornerPetPreferences(isEnabled: true, selectedPet: try XCTUnwrap(CornerPetKind(rawValue: "hot-cat")))
        let controller = CornerPetPanelController(preferences: prefs, assetLoader: loader, fixedHostWindowID: 99001)
        defer { controller.tearDown() }
        XCTAssertEqual(controller.stageView.visual.spec.displayNameZh, "热更猫初版")

        let entry2 = try CornerPetCustomSkinLoader.createQuickSkin(
            CustomCornerPetQuickCreateRequest(
                skinId: "hot-cat",
                displayNameZh: "热更猫二版",
                displayNameEn: "Hot Cat v2",
                eyeStyle: .feline,
                bodyImageSourceURL: bodySrc
            ),
            rootDirectoryURL: tempRootDir
        )
        loader.updateCustomEntries([entry2])
        controller.reloadCurrentPetVisual()
        XCTAssertEqual(controller.stageView.visual.spec.displayNameZh, "热更猫二版")
    }

    private func writeSolidPNG(to url: URL, width: Int, height: Int) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "AppTestPNG", code: 1)
        }
        ctx.setFillColor(CGColor(red: 0.9, green: 0.6, blue: 0.3, alpha: 1.0))
        ctx.fill(CGRect(x: 10, y: 10, width: width - 20, height: height - 20))
        guard let img = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "AppTestPNG", code: 2)
        }
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}
