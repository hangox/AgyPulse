import AgyPulseCore
import CoreGraphics
import Foundation
import ImageIO
import XCTest

/// 金渐层大猫（golden-cat）外侧专属歪头扶框探头（side-peek）几何、四向视线、零绿溢与双斜爪测试
final class CornerPetGoldenCatSidePeekTests: XCTestCase {
    func testGoldenCatUsesOuterDedicatedSidePeekZeroOcclusionAndFourWayGaze() throws {
        let spec = CornerPetRigManifest.defaultGoldenCatSpec
        let sideSpec = try XCTUnwrap(spec.sidePeek)
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let rightHost = CGRect(x: 120, y: 40, width: 1180, height: 909)
        let leftHost = CGRect(x: 240, y: 40, width: 1272, height: 909)

        XCTAssertEqual(spec.activeEyes(isSideEdgeDock: true), sideSpec.eyes)
        XCTAssertEqual(spec.activePettingZone(isSideEdgeDock: true), sideSpec.pettingZone)
        XCTAssertLessThanOrEqual(sideSpec.pawOverhangMaxNormalizedX, sideSpec.wallAnchorNormalizedX)

        let rightLayout = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: rightHost,
            spec: spec,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto, sideEdgeNormalizedY: 0.42),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(rightLayout.resolvedEdge, .rightEdge)
        XCTAssertTrue(rightLayout.usesDedicatedSidePeek)
        XCTAssertEqual(rightLayout.petFrameCocoa.minX, rightHost.maxX, accuracy: 0.5)
        XCTAssertEqual(rightLayout.sideWallLineLocalX ?? -1, 0, accuracy: 0.5)
        verifyFourWayGaze(spec: spec, sideSpec: sideSpec, layout: rightLayout)

        let leftLayout = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: leftHost,
            spec: spec,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto, sideEdgeNormalizedY: 0.42),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(leftLayout.resolvedEdge, .leftEdge)
        XCTAssertTrue(leftLayout.usesDedicatedSidePeek)
        XCTAssertEqual(leftLayout.petFrameCocoa.maxX, leftHost.minX, accuracy: 0.5)
        XCTAssertEqual(leftLayout.sideWallLineLocalX ?? -1, leftLayout.stageSize.width, accuracy: 0.5)
        verifyFourWayGaze(spec: spec, sideSpec: sideSpec, layout: leftLayout)
    }

    func testGoldenCatSidePeekAssetsExistHaveZeroGreenSpillAndTypingPawsPulse() throws {
        let spec = CornerPetRigManifest.defaultGoldenCatSpec
        let sideSpec = try XCTUnwrap(spec.sidePeek)
        let basePath = try XCTUnwrap(sideSpec.baseHeadBodyImage)
        let upperPath = try XCTUnwrap(sideSpec.pawUpperImage)
        let lowerPath = try XCTUnwrap(sideSpec.pawLowerImage)
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources", isDirectory: true)
            .appendingPathComponent("CornerPet", isDirectory: true)

        let bodyURL = root.appendingPathComponent(sideSpec.image, isDirectory: false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bodyURL.path), "缺少金渐层侧探完整立绘: \(sideSpec.image)")

        for rel in [basePath, upperPath, lowerPath] {
            let url = root.appendingPathComponent(rel, isDirectory: false)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "缺少金渐层侧探分层资源: \(rel)")
            let greenCount = try countGreenSpillPixels(at: url)
            XCTAssertEqual(greenCount, 0, "\(rel) 存在绿溢像素: \(greenCount)")
        }

        var engine = CornerPetRigEngine()
        engine.recordTypingKeystroke(isReturnKey: false)
        let snap1 = engine.step(input: CornerPetTickInput(
            dt: 1.0 / 60.0,
            spec: spec,
            typingReactionEnabled: true,
            isSideEdgeDock: true
        ))
        XCTAssertLessThan(snap1.pawLeftLiftNormalizedY, -0.002)

        engine.recordTypingKeystroke(isReturnKey: true)
        let snap2 = engine.step(input: CornerPetTickInput(
            dt: 1.0 / 60.0,
            spec: spec,
            typingReactionEnabled: true,
            isSideEdgeDock: true
        ))
        XCTAssertLessThan(snap2.pawRightLiftNormalizedY, -0.002)
        XCTAssertEqual(snap2.eyeSparkleOpacity, 0.0, accuracy: 1e-6)
        XCTAssertGreaterThan(snap2.headTiltRadians, 0.001)
    }

    private func verifyFourWayGaze(
        spec: CornerPetRigSpec,
        sideSpec: CornerPetSidePeekSpec,
        layout: CornerPetSolvedLayout
    ) {
        let center = CGPoint(x: layout.petFrameCocoa.midX, y: layout.petFrameCocoa.midY)
        let spriteRect = CGRect(
            origin: CGPoint(x: layout.stageSize.width * (1.0 - CGFloat(sideSpec.wallAnchorNormalizedX)), y: 0),
            size: layout.stageSize
        )
        let dirs = [
            (screenPt: CGPoint(x: center.x - 420, y: center.y), dir: CGPoint(x: -1, y: 0)),
            (screenPt: CGPoint(x: center.x + 420, y: center.y), dir: CGPoint(x: 1, y: 0)),
            (screenPt: CGPoint(x: center.x, y: center.y + 320), dir: CGPoint(x: 0, y: 1)),
            (screenPt: CGPoint(x: center.x, y: center.y - 320), dir: CGPoint(x: 0, y: -1)),
        ]
        for (screenPt, expected) in dirs {
            let ptr = CornerPetGeometryPlanner.normalizedPointInSprite(
                screenPointCocoa: screenPt,
                petFrameCocoa: layout.petFrameCocoa,
                resolvedEdge: layout.resolvedEdge,
                spriteFrameInStage: spriteRect,
                unrotatedStageSize: layout.stageSize,
                usesDedicatedSidePeek: true
            )
            XCTAssertNotNil(ptr)
            var engine = CornerPetRigEngine()
            for _ in 0..<24 {
                engine.step(input: CornerPetTickInput(
                    dt: 1.0 / 60.0,
                    spec: spec,
                    pointerNormalizedInStage: ptr,
                    eyeTrackingEnabled: true,
                    isSideEdgeDock: true
                ))
            }
            let comp = CornerPetRigEngine.compensateTiltedGazeOffset(
                engine.snapshot.leftPupilOffsetNormalized,
                tiltRadians: sideSpec.headBaseTiltRadians
            )
            let cosT = cos(sideSpec.headBaseTiltRadians)
            let sinT = sin(sideSpec.headBaseTiltRadians)
            let mirrorSign: Double = layout.resolvedEdge == .rightEdge ? -1.0 : 1.0
            let screenVec = CGPoint(x: (comp.x * cosT - comp.y * sinT) * mirrorSign, y: -(comp.x * sinT + comp.y * cosT))
            let len = hypot(screenVec.x, screenVec.y)
            XCTAssertGreaterThan(len, 0.004)
            let cosAngle = (screenVec.x * expected.x + screenVec.y * expected.y) / len
            XCTAssertGreaterThan(cosAngle, 0.94, "\(layout.resolvedEdge) 侧向歪头眼神偏差: \(screenVec)")
        }
    }

    private func countGreenSpillPixels(at url: URL) throws -> Int {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let cgImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let width = cgImage.width
        let height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        var count = 0
        for idx in stride(from: 0, to: bytes.count, by: 4) {
            let alpha = Int(bytes[idx + 3])
            guard alpha > 20 else { continue }
            let red = Int(bytes[idx]) * 255 / alpha
            let green = Int(bytes[idx + 1]) * 255 / alpha
            let blue = Int(bytes[idx + 2]) * 255 / alpha
            if green - max(red, blue) > 14 { count += 1 }
        }
        return count
    }
}
