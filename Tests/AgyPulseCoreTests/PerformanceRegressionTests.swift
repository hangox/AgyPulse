@testable import AgyPulseCore
import CoreGraphics
import Foundation
import XCTest

final class PerformanceRegressionTests: XCTestCase {
    func testTopWindowIDSkipsTransparentAndProbeWindows() {
        let windows = [
            ScreenWindowEntry(
                windowID: 1, ownerPID: 10, ownerName: "Ghost", layer: 0, alpha: 0.01,
                boundsQuartz: CGRect(x: 0, y: 0, width: 500, height: 500)
            ),
            ScreenWindowEntry(
                windowID: 2, ownerPID: 11, ownerName: "Probe", layer: 0, alpha: 1.0,
                boundsQuartz: CGRect(x: 40, y: 40, width: 10, height: 10)
            ),
            ScreenWindowEntry(
                windowID: 3, ownerPID: 12, ownerName: "StatusBar", layer: 25, alpha: 1.0,
                boundsQuartz: CGRect(x: 0, y: 0, width: 500, height: 500)
            ),
            ScreenWindowEntry(
                windowID: 4, ownerPID: 13, ownerName: "HostFront", layer: 0, alpha: 1.0,
                boundsQuartz: CGRect(x: 20, y: 20, width: 300, height: 300)
            ),
            ScreenWindowEntry(
                windowID: 5, ownerPID: 14, ownerName: "HostBack", layer: 0, alpha: 1.0,
                boundsQuartz: CGRect(x: 0, y: 0, width: 600, height: 600)
            ),
        ]

        XCTAssertEqual(WindowOcclusionEvaluator.topWindowID(at: CGPoint(x: 45, y: 45), in: windows), 4)
        XCTAssertEqual(WindowOcclusionEvaluator.topWindowID(at: CGPoint(x: 450, y: 450), in: windows), 5)
        XCTAssertEqual(WindowOcclusionEvaluator.topWindowID(at: CGPoint(x: 900, y: 900), in: windows), 0)
    }

    func testBasketballChickPoseKeyConvergesWithinCacheBudget() {
        var state = ComposerStatusBarPetState(initialX: 120)
        state.activeCompanion = .basketballChick
        state.pose = .run

        var uniqueKeys = Set<ComposerStatusBarPetBodyPoseKey>()
        var hits = 0
        var totalSecondHalf = 0
        let dt = 1.0 / 60.0
        for frame in 0..<600 {
            let t = Double(frame) * dt
            state.gaitPhase = t * 8.5
            state.partHairSwingAngle = sin(t * 7.2) * 0.25
            state.basketballXOffset = sin(t * 3.1) * 1.6
            state.basketballY = abs(sin(t * 8.5)) * 7.0
            state.basketballSpinAngle = t * 5.0
            state.basketballScale = 1.0 + cos(t * 17.0) * 0.08
            let key = ComposerStatusBarPetBodyPoseKey.make(from: state)
            if frame >= 300 {
                totalSecondHalf += 1
                if uniqueKeys.contains(key) {
                    hits += 1
                }
            }
            uniqueKeys.insert(key)
        }

        XCTAssertLessThan(uniqueKeys.count, 240, "篮球小鸡常规运球姿态键不应打穿 320 帧 LRU 缓存")
        let hitRate = Double(hits) / Double(max(1, totalSecondHalf))
        XCTAssertGreaterThan(hitRate, 0.85, "后半程缓存命中率应高于 85%")
    }

    func testDailyUsageSyncEngineInvalidatesCacheOnAtomicOverwrite() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-shard-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = DailyUsageDeviceShard(
            deviceId: "remote-cache-test",
            deviceName: "Test Mac",
            dateKey: "2026-12-25",
            updatedAtSec: 1000,
            conversations: [:],
            recentDays: []
        )
        DailyUsageSyncEngine.writeShardAtomically(first, to: dir)
        let loaded1 = DailyUsageSyncEngine.loadAllRemoteShards(in: dir, excludingDeviceId: "local-dev")
        XCTAssertEqual(loaded1.count, 1)
        XCTAssertEqual(loaded1.first?.deviceName, "Test Mac")

        let cachedAgain = DailyUsageSyncEngine.loadAllRemoteShards(in: dir, excludingDeviceId: "local-dev")
        XCTAssertEqual(cachedAgain.first?.updatedAtSec, 1000)

        var updated = first
        updated.deviceName = "Test Mac Updated"
        updated.updatedAtSec = 1001
        DailyUsageSyncEngine.writeShardAtomically(updated, to: dir)

        let loaded2 = DailyUsageSyncEngine.loadAllRemoteShards(in: dir, excludingDeviceId: "local-dev")
        XCTAssertEqual(loaded2.count, 1)
        XCTAssertEqual(loaded2.first?.deviceName, "Test Mac Updated")
        XCTAssertEqual(loaded2.first?.updatedAtSec, 1001)
    }
}
