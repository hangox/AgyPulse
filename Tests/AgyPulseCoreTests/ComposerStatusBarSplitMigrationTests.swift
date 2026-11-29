import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 验证单套段落保序跨桥滑行、零插队错位、零重叠复现及位移插值曲线
final class ComposerStatusBarSplitMigrationTests: XCTestCase {
    func testPlanRowMigrationsSeparatesMigratingAndTrailingSegments() throws {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let sample = ComposerStatusBarPreviewFixtures.makeSampleSnapshot(now: now)
        let wideModel = ComposerStatusBarEvaluator.evaluate(
            snapshot: sample,
            preferences: .defaultPreferences,
            availableWidth: 860,
            now: now
        )
        let wideBar = CGRect(x: 1090, y: 142, width: 860, height: 26)
        let wideBall = CGRect(x: 1503, y: 138, width: 34, height: 34)
        let wideGap = try XCTUnwrap(
            ComposerStatusBarSplitPlanner.resolveSplitGap(obstacleRectCocoa: wideBall, barFrameCocoa: wideBar)
        )
        let widePlan = ComposerStatusBarSplitPlanner.planSplit(
            displayModel: wideModel,
            barWidth: 860,
            gap: wideGap
        )
        let migrations = ComposerStatusBarSplitPlanner.planRowMigrations(
            displayModel: wideModel,
            splitPlan: widePlan
        )
        let rowMig = try XCTUnwrap(migrations.first)
        XCTAssertTrue(rowMig.droppedSegments.isEmpty)
        XCTAssertEqual(rowMig.trailingSegments.map(\.id), ["speed"])
        XCTAssertFalse(rowMig.migratingSegments.isEmpty)
        XCTAssertEqual(
            rowMig.leftSegments.map(\.id) + rowMig.migratingSegments.map(\.id) + rowMig.trailingSegments.map(\.id),
            wideModel.rows[0].leading.map(\.id) + wideModel.rows[0].trailing.map(\.id)
        )
    }

    func testInterpolatedMigratingXClearsPinchGapAndRespectsBounds() {
        let startX: CGFloat = 290
        let endX: CGFloat = 460
        let maxX: CGFloat = 480
        XCTAssertEqual(
            ComposerStatusBarSplitPlanner.interpolatedMigratingX(
                startX: startX, endX: endX, progress: 0, rightWingMinX: 432, maxX: maxX
            ),
            startX,
            accuracy: 0.01
        )
        let xAtPinch = ComposerStatusBarSplitPlanner.interpolatedMigratingX(
            startX: startX, endX: endX, progress: 0.44, rightWingMinX: 432, maxX: maxX
        )
        XCTAssertGreaterThan((xAtPinch - startX) / (endX - startX), 0.70)
        XCTAssertEqual(
            ComposerStatusBarSplitPlanner.interpolatedMigratingX(
                startX: startX, endX: endX, progress: 1.0, rightWingMinX: 432, maxX: maxX
            ),
            endX,
            accuracy: 0.01
        )
        let xOvershoot = ComposerStatusBarSplitPlanner.interpolatedMigratingX(
            startX: startX, endX: endX, progress: 1.06, rightWingMinX: 432, maxX: maxX
        )
        XCTAssertLessThanOrEqual(xOvershoot, maxX)
    }

    func testPlanRowMigrationsPreservesOriginalOrderWhenSessionDroppedAt756() throws {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let sample = ComposerStatusBarPreviewFixtures.makeSampleSnapshot(now: now)
        let model756 = ComposerStatusBarEvaluator.evaluate(
            snapshot: sample,
            preferences: .defaultPreferences,
            availableWidth: 756,
            now: now
        )
        let bar756 = CGRect(x: 1090, y: 142, width: 756, height: 26)
        let ball756 = CGRect(x: 1451, y: 138, width: 34, height: 34)
        let gap756 = try XCTUnwrap(
            ComposerStatusBarSplitPlanner.resolveSplitGap(obstacleRectCocoa: ball756, barFrameCocoa: bar756)
        )
        let plan756 = ComposerStatusBarSplitPlanner.planSplit(
            displayModel: model756,
            barWidth: 756,
            gap: gap756
        )
        let migrations = ComposerStatusBarSplitPlanner.planRowMigrations(
            displayModel: model756,
            splitPlan: plan756
        )
        let rowMig = try XCTUnwrap(migrations.first)
        let origIDs = model756.rows[0].leading.map(\.id) + model756.rows[0].trailing.map(\.id)
        XCTAssertEqual(rowMig.orderedItems.map(\.id), origIDs)

        let rolesByID = Dictionary(uniqueKeysWithValues: rowMig.orderedItems.map { ($0.id, $0.role) })
        XCTAssertEqual(rolesByID["context"], .left)
        XCTAssertEqual(rolesByID["quota_5h"], .left)
        XCTAssertEqual(rolesByID["quota_weekly"], .migrating)
        XCTAssertEqual(rolesByID["cache"], .migrating)
        XCTAssertEqual(rolesByID["compact"], .migrating)
        XCTAssertEqual(rolesByID["session"], .dropped)
        XCTAssertEqual(rolesByID["speed"], .trailing)
        XCTAssertEqual(rowMig.orderedItems.filter(\.isOriginalTrailing).map(\.id), ["speed"])
    }

    func testSolveRowMigrationGeometryMonotonicWeeklySlideAndZeroOverlapWithDroppedSession() throws {
        let orderedItems = [
            makeMigrationItem("context", role: .left, isTrailing: false),
            makeMigrationItem("quota_5h", role: .left, isTrailing: false),
            makeMigrationItem("quota_weekly", role: .migrating, isTrailing: false),
            makeMigrationItem("cache", role: .migrating, isTrailing: false),
            makeMigrationItem("compact", role: .migrating, isTrailing: false),
            makeMigrationItem("session", role: .dropped, isTrailing: false),
            makeMigrationItem("speed", role: .trailing, isTrailing: true),
        ]
        let widths: [CGFloat] = [115, 145, 95, 66, 76, 82, 52]
        let spec = makeTestLayoutSpec(barWidth: 756, gapMaxX: 400.5)

        var prevWeeklyX: CGFloat?
        for step in stride(from: CGFloat(1.0), through: 0.0, by: -0.05) {
            let geom = ComposerStatusBarSplitPlanner.solveRowMigrationGeometry(
                orderedItems: orderedItems, itemWidths: widths, spec: spec, progress: step
            )
            if let previous = prevWeeklyX {
                XCTAssertLessThanOrEqual(geom.itemX[2], previous + 0.01)
            }
            prevWeeklyX = geom.itemX[2]
            assertZeroHorizontalOverlap(geom: geom, widths: widths, leftIndex: 4, droppedIndex: 5, rightIndex: 6)
        }

        let zeroGeom = ComposerStatusBarSplitPlanner.solveRowMigrationGeometry(
            orderedItems: orderedItems, itemWidths: widths, spec: spec, progress: 0.0
        )
        let negativeGeom = ComposerStatusBarSplitPlanner.solveRowMigrationGeometry(
            orderedItems: orderedItems, itemWidths: widths, spec: spec, progress: -0.04
        )
        assertZeroAndOvershootMatch(zero: zeroGeom, overshoot: negativeGeom, trailingDividerIdx: 5)
    }

    func testSolveRowMigrationGeometryHandlesDroppedItemBetweenMigratingSegments() {
        let orderedItems = [
            makeMigrationItem("context", role: .left, isTrailing: false),
            makeMigrationItem("quota_weekly", role: .migrating, isTrailing: false),
            makeMigrationItem("session", role: .dropped, isTrailing: false),
            makeMigrationItem("compact", role: .migrating, isTrailing: false),
            makeMigrationItem("speed", role: .trailing, isTrailing: true),
        ]
        let widths: [CGFloat] = [120, 90, 80, 72, 52]
        let spec = makeTestLayoutSpec(barWidth: 680, gapMaxX: 365)
        let divStride: CGFloat = 7 * 2 + 0.5

        let splitGeom = ComposerStatusBarSplitPlanner.solveRowMigrationGeometry(
            orderedItems: orderedItems, itemWidths: widths, spec: spec, progress: 1.0
        )
        XCTAssertEqual(splitGeom.itemOpacities[2], 0.0, accuracy: 0.001)
        XCTAssertEqual(splitGeom.itemX[3], splitGeom.itemX[1] + widths[1] + divStride, accuracy: 0.01)
        XCTAssertEqual(splitGeom.dividerOpacities[1], 0.0, accuracy: 0.001)
        XCTAssertEqual(splitGeom.dividerOpacities[2], 1.0, accuracy: 0.001)

        for step in stride(from: CGFloat(1.0), through: 0.0, by: -0.05) {
            let geom = ComposerStatusBarSplitPlanner.solveRowMigrationGeometry(
                orderedItems: orderedItems, itemWidths: widths, spec: spec, progress: step
            )
            assertZeroHorizontalOverlap(geom: geom, widths: widths, leftIndex: 1, droppedIndex: 2, rightIndex: 3)
        }

        let mergedGeom = ComposerStatusBarSplitPlanner.solveRowMigrationGeometry(
            orderedItems: orderedItems, itemWidths: widths, spec: spec, progress: 0.0
        )
        XCTAssertEqual(mergedGeom.itemOpacities[2], 1.0, accuracy: 0.001)
        XCTAssertEqual(mergedGeom.itemX[2], mergedGeom.itemX[1] + widths[1] + divStride, accuracy: 0.01)
        XCTAssertEqual(mergedGeom.itemX[3], mergedGeom.itemX[2] + widths[2] + divStride, accuracy: 0.01)
    }

    private func makeMigrationItem(
        _ id: String,
        role: ComposerStatusBarMigrationItemRole,
        isTrailing: Bool
    ) -> ComposerStatusBarMigrationItem {
        ComposerStatusBarMigrationItem(
            id: id,
            segment: ComposerStatusBarSegment(id: id, label: id, value: "10", detail: nil, tone: .neutral),
            role: role,
            isOriginalTrailing: isTrailing
        )
    }

    private func makeTestLayoutSpec(barWidth: CGFloat, gapMaxX: CGFloat) -> ComposerStatusBarMigrationLayoutSpec {
        ComposerStatusBarMigrationLayoutSpec(
            dotWidth: 6,
            barWidth: barWidth,
            gapMaxX: gapMaxX,
            horizontalPadding: 12,
            itemSpacing: 7,
            showDividers: true
        )
    }

    private func assertZeroHorizontalOverlap(
        geom: ComposerStatusBarMigrationRowGeometry,
        widths: [CGFloat],
        leftIndex: Int,
        droppedIndex: Int,
        rightIndex: Int
    ) {
        guard geom.itemOpacities[droppedIndex] > 0.001 else { return }
        XCTAssertGreaterThanOrEqual(
            geom.itemX[droppedIndex],
            geom.itemX[leftIndex] + widths[leftIndex] - 0.01
        )
        XCTAssertLessThanOrEqual(
            geom.itemX[droppedIndex] + widths[droppedIndex],
            geom.itemX[rightIndex] + 0.01
        )
    }

    private func assertZeroAndOvershootMatch(
        zero: ComposerStatusBarMigrationRowGeometry,
        overshoot: ComposerStatusBarMigrationRowGeometry,
        trailingDividerIdx: Int
    ) {
        for index in zero.itemX.indices {
            XCTAssertEqual(overshoot.itemX[index], zero.itemX[index], accuracy: 0.01)
            XCTAssertEqual(zero.itemOpacities[index], 1.0, accuracy: 0.001)
            XCTAssertEqual(overshoot.itemOpacities[index], 1.0, accuracy: 0.001)
        }
        XCTAssertEqual(zero.dividerOpacities[trailingDividerIdx], 0.0, accuracy: 0.001)
        XCTAssertEqual(overshoot.dividerOpacities[trailingDividerIdx], 0.0, accuracy: 0.001)
    }
}
