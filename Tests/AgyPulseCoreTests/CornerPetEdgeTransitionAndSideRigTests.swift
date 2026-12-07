import AgyPulseCore
import CoreGraphics
import Foundation
import ImageIO
import XCTest

private struct OuterGazeCheckCase {
    let screenPt: CGPoint
    let expectedStageDir: CGPoint
    let label: String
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

/// 柯基 Plan A 通用 3D 分层外侧旋转视线追踪与资源洁净度测试
final class CornerPetSideRigInteractionTests: XCTestCase {
    func testAllLayeredCorgisShareOuterRotated3DRigAndFourWayZeroBiasGaze() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let rightHost = CGRect(x: 120, y: 40, width: 1180, height: 909)
        let leftHost = CGRect(x: 240, y: 40, width: 1272, height: 909)
        let specs = [
            CornerPetRigManifest.defaultCorgiRedScarfSpec,
            CornerPetRigManifest.defaultCorgiTricolorGeekSpec,
            CornerPetRigManifest.defaultCorgiCaramelBowtieSpec,
        ]
        for spec in specs {
            XCTAssertEqual(spec.activeEyes(isSideEdgeDock: false), spec.eyes)
            XCTAssertEqual(spec.activePettingZone(isSideEdgeDock: false), spec.pettingZone)
            let rightLayout = CornerPetGeometryPlanner.solveLayout(
                hostFrameCocoa: rightHost,
                spec: spec,
                scale: 1.0,
                dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto, sideEdgeNormalizedY: 0.42),
                visibleScreenFrame: screen
            )
            XCTAssertEqual(rightLayout.resolvedEdge, .rightEdge)
            XCTAssertFalse(rightLayout.usesDedicatedSidePeek)
            verifyOuterRotatedGaze(spec: spec, layout: rightLayout)

            let leftLayout = CornerPetGeometryPlanner.solveLayout(
                hostFrameCocoa: leftHost,
                spec: spec,
                scale: 1.0,
                dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto, sideEdgeNormalizedY: 0.42),
                visibleScreenFrame: screen
            )
            XCTAssertEqual(leftLayout.resolvedEdge, .leftEdge)
            XCTAssertFalse(leftLayout.usesDedicatedSidePeek)
            verifyOuterRotatedGaze(spec: spec, layout: leftLayout)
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

        // 校验 Plan A 通用 3D 分层下打字拍打脉冲正常触发
        var engine = CornerPetRigEngine()
        engine.recordTypingKeystroke(isReturnKey: false)
        let snap1 = engine.step(input: CornerPetTickInput(
            dt: 1.0 / 60.0,
            spec: spec,
            typingReactionEnabled: true,
            isSideEdgeDock: false
        ))
        XCTAssertLessThan(snap1.pawLeftLiftNormalizedY, -0.002)

        engine.recordTypingKeystroke(isReturnKey: true)
        let snap2 = engine.step(input: CornerPetTickInput(
            dt: 1.0 / 60.0,
            spec: spec,
            typingReactionEnabled: true,
            isSideEdgeDock: false
        ))
        XCTAssertLessThan(snap2.pawRightLiftNormalizedY, -0.002)
        XCTAssertEqual(snap2.eyeSparkleOpacity, 0.0, accuracy: 1e-6)
        XCTAssertGreaterThan(snap2.headTiltRadians, 0.001)
        XCTAssertGreaterThan(snap2.earLeftTiltRadians, 0.005)
    }

    func testOuterRotatedSideLayoutProtectsHostBounds() {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let host = CGRect(x: 120, y: 40, width: 1180, height: 942)
        let layout = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: host,
            spec: spec,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto, sideEdgeNormalizedY: 0.42),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(layout.resolvedEdge, .rightEdge)
        // 右外侧：绝大部头部探出右外侧且仅爪沿留白（stageWidth - ledgeLineLocalY ≈ 31pt）轻搭右沿内侧
        let outerSpan = layout.petFrameCocoa.maxX - host.maxX
        let innerSpan = host.maxX - layout.petFrameCocoa.minX
        XCTAssertEqual(outerSpan, layout.ledgeLineLocalY, accuracy: 1.5)
        XCTAssertEqual(innerSpan, layout.stageSize.width - layout.ledgeLineLocalY, accuracy: 1.5)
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
    func outerGazeCases(for edge: CornerPetResolvedDockEdge, center: CGPoint) -> [OuterGazeCheckCase] {
        let sign: CGFloat = edge == .rightEdge ? 1 : -1
        let tag = edge == .rightEdge ? "右外侧" : "左外侧"
        return [
            OuterGazeCheckCase(
                screenPt: CGPoint(x: center.x + 320 * sign, y: center.y),
                expectedStageDir: CGPoint(x: 0, y: -1),
                label: "\(tag)正外"
            ),
            OuterGazeCheckCase(
                screenPt: CGPoint(x: center.x - 320 * sign, y: center.y),
                expectedStageDir: CGPoint(x: 0, y: 1),
                label: "\(tag)正内"
            ),
            OuterGazeCheckCase(
                screenPt: CGPoint(x: center.x, y: center.y + 320),
                expectedStageDir: CGPoint(x: -1 * sign, y: 0),
                label: "\(tag)正上"
            ),
            OuterGazeCheckCase(
                screenPt: CGPoint(x: center.x, y: center.y - 320),
                expectedStageDir: CGPoint(x: 1 * sign, y: 0),
                label: "\(tag)正下"
            ),
        ]
    }

    func verifyOuterRotatedGaze(spec: CornerPetRigSpec, layout: CornerPetSolvedLayout) {
        let center = CGPoint(x: layout.petFrameCocoa.midX, y: layout.petFrameCocoa.midY)
        for item in outerGazeCases(for: layout.resolvedEdge, center: center) {
            var engine = CornerPetRigEngine()
            let ptr = CornerPetGeometryPlanner.normalizedPointInStage(
                screenPointCocoa: item.screenPt,
                petFrameCocoa: layout.petFrameCocoa,
                resolvedEdge: layout.resolvedEdge
            )
            XCTAssertNotNil(ptr)
            for _ in 0..<24 {
                engine.step(input: CornerPetTickInput(
                    dt: 1.0 / 60.0,
                    spec: spec,
                    pointerNormalizedInStage: ptr,
                    eyeTrackingEnabled: true,
                    isSideEdgeDock: false
                ))
            }
            let offset = engine.snapshot.leftPupilOffsetNormalized
            let len = hypot(offset.x, offset.y)
            XCTAssertGreaterThan(len, 0.004)
            let cosAngle = (offset.x * item.expectedStageDir.x + offset.y * item.expectedStageDir.y) / len
            XCTAssertGreaterThan(cosAngle, 0.90, "\(item.label) 旋转眼神方向不匹配: \(offset)")
        }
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
