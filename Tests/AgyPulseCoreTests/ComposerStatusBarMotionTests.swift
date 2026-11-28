import Foundation
import XCTest
@testable import AgyPulseCore

/// 输入框顶部状态条底缘光学动画样式、运动求值器与偏好兼容单测
final class ComposerStatusBarMotionTests: XCTestCase {
    func testMotionStyleDefaultsRoundTripAndBackwardCompatibility() throws {
        XCTAssertEqual(ComposerStatusBarMotionStyle.defaultStyle, .plainLine)
        XCTAssertEqual(DropletDisplayPreferences.defaultPreferences.statusBarMotionStyle, .plainLine)
        XCTAssertEqual(ComposerStatusBarMotionStyle.allCases.count, 5)

        let suiteName = "com.agypulse.statusbar.motion.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropletPreferencesStore(userDefaults: defaults)
        XCTAssertEqual(store.load().statusBarMotionStyle, .plainLine)

        for style in ComposerStatusBarMotionStyle.allCases {
            var prefs = DropletDisplayPreferences.defaultPreferences
            prefs.statusBarMotionStyle = style
            store.save(prefs)
            XCTAssertEqual(store.load().statusBarMotionStyle, style)
            XCTAssertFalse(style.displayTitle.isEmpty)
            XCTAssertFalse(style.subtitle.isEmpty)
        }

        let legacyJSON = """
        {"contrastMode":"auto","contextCapMode":"practical500k","showSpeedUnit":true}
        """
        defaults.set(Data(legacyJSON.utf8), forKey: DropletPreferencesStore.defaultStorageKey)
        XCTAssertEqual(store.load().statusBarMotionStyle, .plainLine)
    }

    func testEvaluateBeamIdleWidthGuardAndReduceMotionFallback() {
        XCTAssertEqual(
            ComposerStatusBarMotionEvaluator.evaluateBeam(
                activityState: .idle,
                width: 760,
                elapsedSec: 1.5,
                reduceMotion: false
            ),
            .hidden
        )
        XCTAssertEqual(
            ComposerStatusBarMotionEvaluator.evaluateBeam(
                activityState: .streaming,
                width: 4,
                elapsedSec: 1.0,
                reduceMotion: false
            ),
            .hidden
        )

        let reduced = ComposerStatusBarMotionEvaluator.evaluateBeam(
            activityState: .thinking,
            width: 620,
            elapsedSec: 2.0,
            reduceMotion: true
        )
        XCTAssertTrue(reduced.isVisible)
        XCTAssertTrue(reduced.isStaticFallback)
        XCTAssertEqual(reduced.centerX, 310, accuracy: 0.01)
        XCTAssertEqual(reduced.beamWidth, 600, accuracy: 0.01)
        XCTAssertEqual(reduced.envelopeAlpha, 1.0, accuracy: 0.001)
    }

    func testEvaluateBeamThinkingBounceSymmetryAndSlowPeriod() {
        XCTAssertEqual(ComposerStatusBarMotionEvaluator.beamPeriodSec(for: .thinking), 4.8, accuracy: 0.001)
        XCTAssertEqual(ComposerStatusBarMotionEvaluator.beamPeriodSec(for: .tool), 4.8, accuracy: 0.001)

        let start = ComposerStatusBarMotionEvaluator.evaluateBeam(
            activityState: .thinking, width: 760, elapsedSec: 0.0, reduceMotion: false
        )
        let mid = ComposerStatusBarMotionEvaluator.evaluateBeam(
            activityState: .thinking, width: 760, elapsedSec: 2.4, reduceMotion: false
        )
        let endCycle = ComposerStatusBarMotionEvaluator.evaluateBeam(
            activityState: .tool, width: 760, elapsedSec: 4.8, reduceMotion: false
        )

        XCTAssertTrue(start.isVisible && !start.isStaticFallback)
        XCTAssertEqual(start.envelopeAlpha, 1.0, accuracy: 0.001)
        XCTAssertGreaterThan(mid.centerX, start.centerX + 300)
        XCTAssertEqual(endCycle.centerX, start.centerX, accuracy: 0.5)
    }

    func testEvaluateBeamStreamingAndCompactingFlowEnvelopeAndWideBand() {
        XCTAssertEqual(ComposerStatusBarMotionEvaluator.beamPeriodSec(for: .streaming), 3.8, accuracy: 0.001)
        XCTAssertEqual(ComposerStatusBarMotionEvaluator.beamPeriodSec(for: .compacting), 3.2, accuracy: 0.001)

        let streamEntry = ComposerStatusBarMotionEvaluator.evaluateBeam(
            activityState: .streaming, width: 760, elapsedSec: 0.0, reduceMotion: false
        )
        let streamMid = ComposerStatusBarMotionEvaluator.evaluateBeam(
            activityState: .streaming, width: 760, elapsedSec: 1.9, reduceMotion: false
        )
        let streamExit = ComposerStatusBarMotionEvaluator.evaluateBeam(
            activityState: .streaming, width: 760, elapsedSec: 3.79, reduceMotion: false
        )
        let compactMid = ComposerStatusBarMotionEvaluator.evaluateBeam(
            activityState: .compacting, width: 760, elapsedSec: 1.6, reduceMotion: false
        )

        XCTAssertEqual(streamEntry.envelopeAlpha, 0.0, accuracy: 0.001)
        XCTAssertEqual(streamMid.envelopeAlpha, 1.0, accuracy: 0.001)
        XCTAssertLessThan(streamExit.envelopeAlpha, 0.1)
        XCTAssertGreaterThan(streamMid.centerX, streamEntry.centerX)
        XCTAssertGreaterThan(compactMid.beamWidth, streamMid.beamWidth)
    }

    func testEvaluateDotBreathAndReduceMotionSafety() {
        XCTAssertNil(ComposerStatusBarMotionEvaluator.dotBreathPeriodSec(for: .idle))
        XCTAssertEqual(ComposerStatusBarMotionEvaluator.dotBreathPeriodSec(for: .thinking) ?? 0, 2.8, accuracy: 0.001)
        XCTAssertEqual(ComposerStatusBarMotionEvaluator.dotBreathPeriodSec(for: .streaming) ?? 0, 1.8, accuracy: 0.001)
        XCTAssertEqual(ComposerStatusBarMotionEvaluator.dotBreathPeriodSec(for: .compacting) ?? 0, 2.0, accuracy: 0.001)

        XCTAssertEqual(
            ComposerStatusBarMotionEvaluator.evaluateDotBreath(activityState: .idle, elapsedSec: 1.0, reduceMotion: false),
            .resting
        )
        XCTAssertEqual(
            ComposerStatusBarMotionEvaluator.evaluateDotBreath(activityState: .streaming, elapsedSec: 0.9, reduceMotion: true),
            .resting
        )

        let thinkMid = ComposerStatusBarMotionEvaluator.evaluateDotBreath(
            activityState: .thinking, elapsedSec: 1.4, reduceMotion: false
        )
        XCTAssertEqual(thinkMid.dotOpacity, 1.0, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(thinkMid.haloScale, 0.75)
        XCTAssertLessThanOrEqual(thinkMid.haloScale, 1.90)
        XCTAssertGreaterThanOrEqual(thinkMid.haloOpacity, 0.0)
        XCTAssertLessThanOrEqual(thinkMid.haloOpacity, 0.48)
    }

    func testPreviewFixturesSupportMultipleActivityStates() {
        let idleSnap = ComposerStatusBarPreviewFixtures.makeSampleSnapshot(activityState: .idle)
        let compactSnap = ComposerStatusBarPreviewFixtures.makeSampleSnapshot(activityState: .compacting)

        XCTAssertEqual(idleSnap.stats.liveActivity.state, .idle)
        XCTAssertEqual(compactSnap.stats.liveActivity.state, .compacting)
        XCTAssertEqual(compactSnap.stats.liveActivity.elapsedSec, 14.0, accuracy: 0.01)
    }
}
