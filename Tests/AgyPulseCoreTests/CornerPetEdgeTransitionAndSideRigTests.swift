import AgyPulseCore
import CoreGraphics
import Foundation
import ImageIO
import XCTest

private struct TiltedGazeCheckCase {
    let screenPt: CGPoint
    let expectedDir: CGPoint
    let label: String
}

private struct SidePeekGazeContext {
    let spec: CornerPetRigSpec
    let tiltRadians: Double
    let layout: CornerPetSolvedLayout
    let spriteRect: CGRect
}

private struct LoadedSidePeekRGBA {
    let width: Int
    let height: Int
    let bytes: [UInt8]
}

/// 柯基顶沿 ↔ 斜侧边两段式转场状态机单元测试
final class CornerPetEdgeTransitionTests: XCTestCase {
    func testTopToSideTwoPhaseTransitionSequence() {
        var machine = CornerPetEdgeTransitionStateMachine()
        let start = machine.beginTransition(from: .topRight, to: .rightEdge)
        XCTAssertEqual(start.phase, .retracting)
        XCTAssertEqual(start.retractProgress, 0.0, accuracy: 1e-6)
        XCTAssertEqual(start.opacity, 1.0, accuracy: 1e-6)
        XCTAssertFalse(start.shouldCommitTargetLayout)

        let commitStep = stepUntilCommit(machine: &machine, maxSteps: 16)
        XCTAssertNotNil(commitStep)
        XCTAssertGreaterThanOrEqual(commitStep ?? 0, 12)
        XCTAssertLessThanOrEqual(commitStep ?? 0, 15)

        let revealStep = stepUntilComplete(machine: &machine, maxSteps: 24)
        XCTAssertNotNil(revealStep)
        XCTAssertGreaterThanOrEqual(revealStep ?? 0, 15)
        XCTAssertLessThanOrEqual(revealStep ?? 0, 19)
        XCTAssertFalse(machine.isActive)
    }

    func testSideToTopReverseSymmetricTransitionSequence() {
        var machine = CornerPetEdgeTransitionStateMachine()
        let start = machine.beginTransition(from: .rightEdge, to: .topRight)
        XCTAssertEqual(start.phase, .retracting)

        XCTAssertNotNil(stepUntilCommit(machine: &machine, maxSteps: 20))
        XCTAssertNotNil(stepUntilComplete(machine: &machine, maxSteps: 24))
        XCTAssertEqual(machine.phase, .idle)
    }

    func testMidRetractReverseCancellationStaysOnOriginalEdge() {
        var machine = CornerPetEdgeTransitionStateMachine()
        machine.beginTransition(from: .topRight, to: .rightEdge)
        for _ in 0..<7 {
            let res = machine.step(dt: 1.0 / 60.0)
            XCTAssertFalse(res.shouldCommitTargetLayout)
        }
        let midRetract = machine.retractProgress
        XCTAssertGreaterThan(midRetract, 0.05)
        XCTAssertLessThan(midRetract, 0.95)

        let cancelled = machine.beginTransition(from: .topRight, to: .topRight)
        XCTAssertEqual(cancelled.phase, .revealing)
        XCTAssertFalse(cancelled.shouldCommitTargetLayout)
        XCTAssertEqual(cancelled.retractProgress, midRetract, accuracy: 1e-6)
        XCTAssertNotNil(stepUntilComplete(machine: &machine, maxSteps: 25))
    }

    func testMidRevealReverseReentersRetractThenCommitsNewEdge() {
        var machine = CornerPetEdgeTransitionStateMachine()
        machine.beginTransition(from: .topRight, to: .rightEdge)
        _ = stepUntilCommit(machine: &machine, maxSteps: 16)
        for _ in 0..<6 {
            machine.step(dt: 1.0 / 60.0)
        }
        XCTAssertEqual(machine.phase, .revealing)

        let reenter = machine.beginTransition(from: .rightEdge, to: .topRight)
        XCTAssertEqual(reenter.phase, .retracting)
        XCTAssertEqual(machine.fromEdge, .rightEdge)
        XCTAssertEqual(machine.targetEdge, .topRight)
        XCTAssertFalse(reenter.shouldCommitTargetLayout)

        XCTAssertNotNil(stepUntilCommit(machine: &machine, maxSteps: 24))
        XCTAssertNotNil(stepUntilComplete(machine: &machine, maxSteps: 24))
    }

    func testReduceMotionAndHiddenRevealBranches() {
        var reducedMachine = CornerPetEdgeTransitionStateMachine()
        let reduced = reducedMachine.beginTransition(from: .topRight, to: .rightEdge, reduceMotion: true)
        XCTAssertEqual(reduced.phase, .idle)
        XCTAssertEqual(reduced.retractProgress, 0.0, accuracy: 1e-6)
        XCTAssertEqual(reduced.opacity, 1.0, accuracy: 1e-6)
        XCTAssertTrue(reduced.shouldCommitTargetLayout)
        XCTAssertTrue(reduced.isCompleted)

        var hiddenMachine = CornerPetEdgeTransitionStateMachine()
        let fromHidden = hiddenMachine.beginTransition(from: .topRight, to: .rightEdge, isCurrentlyHidden: true)
        XCTAssertEqual(fromHidden.phase, .revealing)
        XCTAssertTrue(fromHidden.shouldCommitTargetLayout)
        XCTAssertEqual(fromHidden.retractProgress, 1.0, accuracy: 1e-6)
        XCTAssertEqual(fromHidden.opacity, 0.0, accuracy: 1e-6)
        XCTAssertNotNil(stepUntilComplete(machine: &hiddenMachine, maxSteps: 24))
    }
}

/// 红围巾柯基斜放专属侧边通道、歪头四向零偏角视线与分层双斜爪洁净度测试
final class CornerPetSideRigInteractionTests: XCTestCase {
    func testRedScarfCorgiUsesDedicatedTiltedSidePeekAndFourWayZeroBiasGaze() throws {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        let sideSpec = try XCTUnwrap(spec.sidePeek)
        let host = CGRect(x: 0, y: 0, width: 1440, height: 900)

        XCTAssertEqual(spec.activeEyes(isSideEdgeDock: true), sideSpec.eyes)
        XCTAssertEqual(spec.activePettingZone(isSideEdgeDock: true), sideSpec.pettingZone)

        let rightLayout = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: host,
            spec: spec,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .rightEdge, sideEdgeNormalizedY: 0.42),
            visibleScreenFrame: host
        )
        XCTAssertTrue(rightLayout.usesDedicatedSidePeek)
        XCTAssertEqual(rightLayout.stageSize.width, rightLayout.stageSize.height, accuracy: 0.5)

        let stageSize = rightLayout.stageSize
        let baseSlideX = stageSize.width * (1.0 - CGFloat(sideSpec.wallAnchorNormalizedX))
        let spriteRect = CGRect(origin: CGPoint(x: baseSlideX, y: 0), size: stageSize)
        let center = CGPoint(x: rightLayout.petFrameCocoa.midX, y: rightLayout.petFrameCocoa.midY)

        let cases = [
            TiltedGazeCheckCase(screenPt: CGPoint(x: center.x - 420, y: center.y), expectedDir: CGPoint(x: -1, y: 0), label: "正左"),
            TiltedGazeCheckCase(screenPt: CGPoint(x: center.x + 120, y: center.y), expectedDir: CGPoint(x: 1, y: 0), label: "正右"),
            TiltedGazeCheckCase(screenPt: CGPoint(x: center.x, y: center.y + 320), expectedDir: CGPoint(x: 0, y: 1), label: "正上"),
            TiltedGazeCheckCase(screenPt: CGPoint(x: center.x, y: center.y - 320), expectedDir: CGPoint(x: 0, y: -1), label: "正下"),
        ]
        let gazeCtx = SidePeekGazeContext(
            spec: spec,
            tiltRadians: sideSpec.headBaseTiltRadians,
            layout: rightLayout,
            spriteRect: spriteRect
        )
        for item in cases {
            verifyTiltedGaze(context: gazeCtx, item: item)
        }
    }

    func testRedScarfSidePeekLayeredPawsStayInsideScreenAndHaveZeroGreenSpill() throws {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        let sideSpec = try XCTUnwrap(spec.sidePeek)
        let basePath = try XCTUnwrap(sideSpec.baseHeadBodyImage)
        let upperPath = try XCTUnwrap(sideSpec.pawUpperImage)
        let lowerPath = try XCTUnwrap(sideSpec.pawLowerImage)
        let root = cornerPetResourcesURL()

        for rel in [basePath, upperPath, lowerPath] {
            let url = root.appendingPathComponent(rel)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "缺少斜侧边分层资源: \(rel)")
            let greenCount = try countGreenSpillPixels(at: url)
            XCTAssertEqual(greenCount, 0, "\(rel) 存在绿溢像素: \(greenCount)")
        }

        // 双爪指尖右沿必须紧贴 wallAnchorNormalizedX 内侧不切手，且支点严格位于各自的左侧腕部衔接处
        let wallX = Int((sideSpec.wallAnchorNormalizedX * 512.0).rounded())
        let upperBounds = try opaqueXBounds(at: root.appendingPathComponent(upperPath))
        let lowerBounds = try opaqueXBounds(at: root.appendingPathComponent(lowerPath))
        for (rel, bounds) in [(upperPath, upperBounds), (lowerPath, lowerBounds)] {
            XCTAssertLessThanOrEqual(bounds.upperBound, wallX, "\(rel) 超出右墙沿将被全屏切边")
            XCTAssertGreaterThanOrEqual(bounds.upperBound, wallX - 4, "\(rel) 指尖未贴紧右窗沿")
        }
        let upperCentroid = try opaqueCentroidNormalized(at: root.appendingPathComponent(upperPath))
        let lowerCentroid = try opaqueCentroidNormalized(at: root.appendingPathComponent(lowerPath))
        let upperPivot = try XCTUnwrap(sideSpec.pawUpperPivot)
        let lowerPivot = try XCTUnwrap(sideSpec.pawLowerPivot)
        XCTAssertLessThan(upperPivot.x, upperCentroid.x, "上爪支点须在左侧腕部衔接处")
        XCTAssertLessThan(lowerPivot.x, lowerCentroid.x, "下爪支点须在左侧腕部衔接处")
        XCTAssertGreaterThanOrEqual(upperPivot.x, Double(upperBounds.lowerBound) / 512.0)
        XCTAssertGreaterThanOrEqual(lowerPivot.x, Double(lowerBounds.lowerBound) / 512.0)
        XCTAssertEqual(upperCentroid.y, upperPivot.y, accuracy: 0.02)
        XCTAssertEqual(lowerCentroid.y, lowerPivot.y, accuracy: 0.02)

        // 校验侧边打字拍打脉冲正常触发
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
        XCTAssertGreaterThan(snap2.earLeftTiltRadians, 0.005)
    }

    func testRedScarfCompactSidePeekIntrusionAndEyeClearance() throws {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        let sideSpec = try XCTUnwrap(spec.sidePeek)
        let basePath = try XCTUnwrap(sideSpec.baseHeadBodyImage)
        let bounds = try opaqueXBounds(at: cornerPetResourcesURL().appendingPathComponent(basePath))
        let host = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let layout = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: host,
            spec: spec,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .rightEdge, sideEdgeNormalizedY: 0.42),
            visibleScreenFrame: host
        )
        let wallX = Int((sideSpec.wallAnchorNormalizedX * 512.0).rounded())
        let intrusionPt = Double(wallX - bounds.lowerBound) / 512.0 * Double(layout.stageSize.width)
        XCTAssertGreaterThanOrEqual(intrusionPt, 58.0, "半头探出过少会导致五官受挤: \(intrusionPt)pt")
        XCTAssertLessThanOrEqual(intrusionPt, 86.0, "侧边探头占宽仍过大（应控制在半头小巧比例）: \(intrusionPt)pt")
        XCTAssertEqual(Double(bounds.lowerBound) / 512.0, sideSpec.contentStartNormalizedX, accuracy: 0.01)

        // 双眼外框均须完整处于右墙沿左侧，避免切眼
        XCTAssertLessThan(sideSpec.eyes.left.centerX + sideSpec.eyes.left.radiusX * 1.04, sideSpec.wallAnchorNormalizedX)
        XCTAssertLessThan(sideSpec.eyes.right.centerX + sideSpec.eyes.right.radiusX * 1.04, sideSpec.wallAnchorNormalizedX)
    }
}

private extension CornerPetEdgeTransitionTests {
    func stepUntilCommit(machine: inout CornerPetEdgeTransitionStateMachine, maxSteps: Int) -> Int? {
        var prevRetract = machine.retractProgress
        var prevOpacity = machine.opacity
        for step in 1...maxSteps {
            let res = machine.step(dt: 1.0 / 60.0)
            if res.shouldCommitTargetLayout {
                XCTAssertEqual(res.phase, .revealing)
                XCTAssertEqual(res.retractProgress, 1.0, accuracy: 1e-6)
                XCTAssertEqual(res.opacity, 0.0, accuracy: 1e-6)
                return step
            }
            XCTAssertEqual(res.phase, .retracting)
            XCTAssertGreaterThanOrEqual(res.retractProgress, prevRetract - 1e-6)
            XCTAssertLessThanOrEqual(res.opacity, prevOpacity + 1e-6)
            prevRetract = res.retractProgress
            prevOpacity = res.opacity
        }
        return nil
    }

    func stepUntilComplete(machine: inout CornerPetEdgeTransitionStateMachine, maxSteps: Int) -> Int? {
        var prevRetract = machine.retractProgress
        var prevOpacity = machine.opacity
        for step in 1...maxSteps {
            let res = machine.step(dt: 1.0 / 60.0)
            XCTAssertFalse(res.shouldCommitTargetLayout)
            if res.isCompleted {
                XCTAssertEqual(res.phase, .idle)
                XCTAssertEqual(res.retractProgress, 0.0, accuracy: 1e-6)
                XCTAssertEqual(res.opacity, 1.0, accuracy: 1e-6)
                return step
            }
            XCTAssertEqual(res.phase, .revealing)
            XCTAssertLessThanOrEqual(res.retractProgress, prevRetract + 1e-6)
            XCTAssertGreaterThanOrEqual(res.opacity, prevOpacity - 1e-6)
            prevRetract = res.retractProgress
            prevOpacity = res.opacity
        }
        return nil
    }
}

private extension CornerPetSideRigInteractionTests {
    func verifyTiltedGaze(
        context: SidePeekGazeContext,
        item: TiltedGazeCheckCase
    ) {
        var engine = CornerPetRigEngine()
        let ptr = CornerPetGeometryPlanner.normalizedPointInSprite(
            screenPointCocoa: item.screenPt,
            petFrameCocoa: context.layout.petFrameCocoa,
            resolvedEdge: .rightEdge,
            spriteFrameInStage: context.spriteRect,
            unrotatedStageSize: context.layout.stageSize,
            usesDedicatedSidePeek: true
        )
        XCTAssertNotNil(ptr)
        for _ in 0..<24 {
            engine.step(input: CornerPetTickInput(
                dt: 1.0 / 60.0,
                spec: context.spec,
                pointerNormalizedInStage: ptr,
                eyeTrackingEnabled: true,
                isSideEdgeDock: true
            ))
        }
        let compensated = CornerPetRigEngine.compensateTiltedGazeOffset(
            engine.snapshot.leftPupilOffsetNormalized,
            tiltRadians: context.tiltRadians
        )
        // 经过旋转后的眼眶容器正向变换回屏幕坐标（Cocoa Y 向上需取反 flipped Y）
        let cosT = cos(context.tiltRadians)
        let sinT = sin(context.tiltRadians)
        let canvasDx = compensated.x * cosT - compensated.y * sinT
        let canvasDy = compensated.x * sinT + compensated.y * cosT
        let screenVec = CGPoint(x: canvasDx, y: -canvasDy)
        let len = hypot(screenVec.x, screenVec.y)
        XCTAssertGreaterThan(len, 0.004)
        let cosAngle = (screenVec.x * item.expectedDir.x + screenVec.y * item.expectedDir.y) / len
        XCTAssertGreaterThan(cosAngle, 0.96, "\(item.label) 歪头眼神方向存在角度偏斜: \(screenVec)")
    }

    func cornerPetResourcesURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources", isDirectory: true)
            .appendingPathComponent("CornerPet", isDirectory: true)
    }

    func loadRGBA(at url: URL) throws -> LoadedSidePeekRGBA {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let cgImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let w = cgImage.width
        let h = cgImage.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        return LoadedSidePeekRGBA(width: w, height: h, bytes: bytes)
    }

    func countGreenSpillPixels(at url: URL) throws -> Int {
        let img = try loadRGBA(at: url)
        var count = 0
        for i in stride(from: 0, to: img.bytes.count, by: 4) {
            let a = Int(img.bytes[i + 3])
            guard a > 20 else { continue }
            let r = Int(img.bytes[i]) * 255 / a
            let g = Int(img.bytes[i + 1]) * 255 / a
            let b = Int(img.bytes[i + 2]) * 255 / a
            if g - max(r, b) > 14 { count += 1 }
        }
        return count
    }

    func opaqueXBounds(at url: URL) throws -> ClosedRange<Int> {
        let img = try loadRGBA(at: url)
        var minX = img.width
        var maxX = 0
        for y in 0..<img.height {
            for x in 0..<img.width where img.bytes[(y * img.width + x) * 4 + 3] > 20 {
                minX = min(minX, x)
                maxX = max(maxX, x)
            }
        }
        return min(minX, maxX)...maxX
    }

    func opaqueCentroidNormalized(at url: URL) throws -> CGPoint {
        let img = try loadRGBA(at: url)
        var sumX = 0.0
        var sumY = 0.0
        var mass = 0.0
        for y in 0..<img.height {
            for x in 0..<img.width {
                let a = Double(img.bytes[(y * img.width + x) * 4 + 3])
                guard a > 20 else { continue }
                sumX += Double(x) * a
                sumY += Double(y) * a
                mass += a
            }
        }
        XCTAssertGreaterThan(mass, 0)
        return CGPoint(x: sumX / mass / Double(img.width), y: sumY / mass / Double(img.height))
    }
}
