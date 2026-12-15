@testable import AgyPulseCore
import Foundation
import XCTest

private final class StubAntigravityDiskProbe: AntigravityProcessDiskProbing, @unchecked Sendable {
    var samples: [DiskWriteProcessSample] = []
    var hostVersion = DiskWriteHostVersionInfo.unknown
    var suspectLog: DiskWriteLargeTaskLogInfo?

    func sampleProcesses() -> [DiskWriteProcessSample] {
        samples
    }

    func detectHostVersion(samplePaths: [String]) -> DiskWriteHostVersionInfo {
        _ = samplePaths
        return hostVersion
    }

    func findSuspectLargeTaskLog(
        antigravityDir: URL,
        conversationId: String,
        now: Date
    ) -> DiskWriteLargeTaskLogInfo? {
        _ = (antigravityDir, conversationId, now)
        return suspectLog
    }
}

private final class MutableClock: @unchecked Sendable {
    var now: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_760_000_000)) {
        self.now = start
    }

    func advance(by seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

final class DiskWriteAlertTests: XCTestCase {
    func testVersionMatcherIdentifiesAffectedAndFixedVersions() {
        XCTAssertFalse(DiskWriteVersionMatcher.isKnownAffectedVersion("2.35.9"))
        XCTAssertTrue(DiskWriteVersionMatcher.isKnownAffectedVersion("2.36.0"))
        XCTAssertTrue(DiskWriteVersionMatcher.isKnownAffectedVersion("2.40.0"))
        XCTAssertFalse(DiskWriteVersionMatcher.isKnownAffectedVersion("2.40.1"))
        XCTAssertTrue(DiskWriteVersionMatcher.isKnownAffectedVersion("v2.40.1-rc.1"))
        XCTAssertTrue(DiskWriteVersionMatcher.isKnownAffectedVersion("2.41.0"))
        XCTAssertFalse(DiskWriteVersionMatcher.isKnownAffectedVersion("2.41.1"))
        XCTAssertFalse(DiskWriteVersionMatcher.isFixedVersion("2.41.0"))
        XCTAssertTrue(DiskWriteVersionMatcher.isFixedVersion("2.41.1"))
        XCTAssertFalse(DiskWriteVersionMatcher.isFixedVersion("2.41.1-rc.1"))
        XCTAssertFalse(DiskWriteVersionMatcher.isFixedVersion("2.41.2"))
        XCTAssertFalse(DiskWriteVersionMatcher.isFixedVersion("2.40.1"))
        XCTAssertNil(DiskWriteVersionMatcher.parseSemver(nil))
        XCTAssertNil(DiskWriteVersionMatcher.parseSemver("invalid"))
    }

    func testByteAndRateFormatting() {
        XCTAssertEqual(DiskWriteByteFormatter.formatBytes(512), "512 B")
        XCTAssertEqual(DiskWriteByteFormatter.formatBytes(48_000), "48 KB")
        XCTAssertEqual(DiskWriteByteFormatter.formatBytes(602_000_000), "602 MB")
        XCTAssertEqual(DiskWriteByteFormatter.formatBytes(3_840_000_000), "3.84 GB")
        XCTAssertEqual(DiskWriteByteFormatter.formatBytes(1_710_000_000), "1.71 GB")
        XCTAssertEqual(DiskWriteByteFormatter.formatRate(426_000), "426 KB/s")
        XCTAssertEqual(DiskWriteByteFormatter.formatRate(28_500_000), "28.5 MB/s")
        XCTAssertEqual(DiskWriteByteFormatter.formatRate(186_000_000), "186 MB/s")
        XCTAssertEqual(DiskWriteByteFormatter.formatRate(1_690_000_000), "1.69 GB/s")
    }

    func testBaselineSingleSpikeConsecutiveBreachAndRecovery() {
        let probe = StubAntigravityDiskProbe()
        let clock = MutableClock()
        let monitor = DiskWriteMonitor(probe: probe, minPollIntervalSec: 3.0) { clock.now }
        let config = DiskWriteAlertConfig(isEnabled: true, warningRateMBps: 20.0)
        let dummyDir = URL(fileURLWithPath: "/tmp/agypulse-test", isDirectory: true)

        // 1. 首次基线：即便历史累计已达 10 GB，也不得误报
        probe.samples = [makeSample(pid: 100, diskBytes: 10_000_000_000)]
        let first = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
        XCTAssertEqual(first.level, .none)
        XCTAssertFalse(first.shouldShowDropletPopup)

        // 2. 单次超标脉冲（3 秒写入 90 MB = 30 MB/s）：尚不触发
        clock.advance(by: 3.0)
        probe.samples = [makeSample(pid: 100, diskBytes: 10_090_000_000)]
        let spike1 = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
        XCTAssertEqual(spike1.level, .none)

        // 3. 回落到 1 MB/s，清除连续超标计数
        clock.advance(by: 3.0)
        probe.samples = [makeSample(pid: 100, diskBytes: 10_093_000_000)]
        let cooled = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
        XCTAssertEqual(cooled.level, .none)

        // 4. 连续两次超标（25 MB/s -> 30 MB/s），触发 warning
        clock.advance(by: 3.0)
        probe.samples = [makeSample(pid: 100, diskBytes: 10_168_000_000)]
        _ = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
        clock.advance(by: 3.0)
        probe.samples = [makeSample(pid: 100, diskBytes: 10_258_000_000)]
        let warned = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
        XCTAssertEqual(warned.level, .warning)
        XCTAssertTrue(warned.shouldShowDropletPopup)
        XCTAssertEqual(warned.currentRateBps, 30_000_000, accuracy: 1000)

        // 5. 回落到 0 MB/s 需持续 15s 才解除
        clock.advance(by: 3.0)
        let hold1 = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
        XCTAssertEqual(hold1.level, .warning)
        clock.advance(by: 16.0)
        let recovered = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
        XCTAssertEqual(recovered.level, .none)
    }

    func testInstantCriticalNewPIDGuardAffectedVersionAndSnoozeEscalation() {
        let probe = StubAntigravityDiskProbe()
        probe.hostVersion = DiskWriteHostVersionInfo(
            installedVersion: "2.40.1",
            isAffectedVersion: true,
            stagedUpdateVersion: "2.41.1",
            hasFixedUpdateReady: true
        )
        let clock = MutableClock()
        let monitor = DiskWriteMonitor(probe: probe, minPollIntervalSec: 3.0) { clock.now }
        let config = DiskWriteAlertConfig(isEnabled: true, warningRateMBps: 20.0)
        let dummyDir = URL(fileURLWithPath: "/tmp/agypulse-test", isDirectory: true)

        // 基线
        probe.samples = [makeSample(pid: 100, diskBytes: 1_000_000_000)]
        _ = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")

        // 新进程 pid=200 首次出现带 5 GB 累计写入，绝不能算进瞬时增量；同时 pid=100 写入 21 MB（7 MB/s >= 5 MB/s 受影响提前线）
        clock.advance(by: 3.0)
        probe.samples = [
            makeSample(pid: 100, diskBytes: 1_021_000_000),
            makeSample(pid: 200, diskBytes: 5_000_000_000),
        ]
        let step1 = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
        XCTAssertEqual(step1.level, .none)
        XCTAssertEqual(step1.currentRateBps, 7_000_000, accuracy: 1000)

        // 第二次保持 7 MB/s：受影响版本触发 warning
        clock.advance(by: 3.0)
        probe.samples = [
            makeSample(pid: 100, diskBytes: 1_042_000_000),
            makeSample(pid: 200, diskBytes: 5_000_000_000),
        ]
        let warned = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
        XCTAssertEqual(warned.level, .warning)
        XCTAssertTrue(warned.shouldShowDropletPopup)

        // 点击忽略 30 分钟后应压制弹窗
        let snoozed = monitor.snoozeCurrentAlert()
        XCTAssertTrue(snoozed.isSnoozed)
        XCTAssertFalse(snoozed.shouldShowDropletPopup)

        // 若单周期暴涨至 >= 200 MB/s（3 秒 660 MB = 220 MB/s），立刻升级为 critical 并破冰弹窗
        clock.advance(by: 3.0)
        probe.samples = [
            makeSample(pid: 100, diskBytes: 1_702_000_000),
            makeSample(pid: 200, diskBytes: 5_000_000_000),
        ]
        let escalated = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
        XCTAssertEqual(escalated.level, .critical)
        XCTAssertFalse(escalated.isSnoozed)
        XCTAssertTrue(escalated.shouldShowDropletPopup)

        // 关闭总开关后立刻重置
        let disabled = monitor.pollIfNeeded(
            config: DiskWriteAlertConfig(isEnabled: false, warningRateMBps: 20.0),
            antigravityDir: dummyDir,
            conversationId: "c1"
        )
        XCTAssertEqual(disabled, .empty)
    }

    func testDropletPreferencesBackwardCompatibleDecodingForDiskWriteAlert() throws {
        let legacyJSON = Data("""
        {
          "contrastMode": "auto",
          "contextCapMode": "practical500k",
          "showSpeedUnit": true,
          "outerHairlineWidth": 1.0,
          "glassIntensity": "clear",
          "ringGlowStyle": "soft",
          "showTaskHintPill": true,
          "showDroplet": true,
          "showComposerStatusBar": true,
          "showQuotaDecimals": true
        }
        """.utf8)

        let decodedLegacy = try JSONDecoder().decode(DropletDisplayPreferences.self, from: legacyJSON)
        XCTAssertTrue(decodedLegacy.diskWriteAlertEnabled)
        XCTAssertEqual(decodedLegacy.diskWriteWarningRateMBps, DropletDisplayPreferences.defaultDiskWriteWarningRateMBps)

        var custom = DropletDisplayPreferences.defaultPreferences
        custom.diskWriteAlertEnabled = false
        custom.diskWriteWarningRateMBps = 50
        let encoded = try JSONEncoder().encode(custom)
        let roundTrip = try JSONDecoder().decode(DropletDisplayPreferences.self, from: encoded)
        XCTAssertFalse(roundTrip.diskWriteAlertEnabled)
        XCTAssertEqual(roundTrip.diskWriteWarningRateMBps, 50)
    }

    func testConcurrentPollSnoozeAndResetAreThreadSafe() async {
        let probe = StubAntigravityDiskProbe()
        probe.samples = [makeSample(pid: 100, diskBytes: 1_000_000)]
        let monitor = DiskWriteMonitor(probe: probe, minPollIntervalSec: 0)
        let config = DiskWriteAlertConfig(isEnabled: true, warningRateMBps: 20.0)
        let dummyDir = URL(fileURLWithPath: "/tmp/agypulse-test-concurrent", isDirectory: true)

        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<6 {
                group.addTask {
                    for iter in 0..<60 {
                        if worker % 3 == 0 {
                            _ = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
                        } else if iter % 10 == 0 {
                            _ = monitor.snoozeCurrentAlert()
                        } else if iter % 15 == 0 {
                            monitor.resetState()
                        } else {
                            _ = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
                        }
                    }
                }
            }
        }
        let normal = monitor.pollIfNeeded(config: config, antigravityDir: dummyDir, conversationId: "c1")
        XCTAssertEqual(normal.level, .none)
    }

    private func makeSample(pid: Int32, diskBytes: UInt64) -> DiskWriteProcessSample {
        DiskWriteProcessSample(
            pid: pid,
            roleName: "language_server",
            executablePath: "/Applications/Antigravity.app/Contents/Resources/bin/language_server",
            diskWrittenBytes: diskBytes,
            logicalWrittenBytes: diskBytes
        )
    }
}
