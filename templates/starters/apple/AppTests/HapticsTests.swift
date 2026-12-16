#if MODULE_HAPTICS
import CoreHaptics
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// The engine never crashes the app or blocks it, on a device with a haptic motor or without one.
struct HapticsTests {
    @Test func theEngineStartsWhenWantedAndStartsAgainAfterAStopOrAReset() {
        var lifecycle = HapticLifecycle(isSupported: true)
        #expect(lifecycle.step == .start)
        lifecycle.started()
        #expect(lifecycle.step == .play)

        lifecycle.stopped()  // Idle, a call, or leaving the screen.
        #expect(lifecycle.step == .start)

        lifecycle.started()
        let before = lifecycle.generation
        let restarts = lifecycle.reset()
        #expect(restarts, "a reset while running asks for a restart")
        #expect(lifecycle.step == .start)
        #expect(lifecycle.generation != before, "a live player from before the reset is dropped")
    }

    @Test func aDeviceWithNoHapticMotorPlaysNothingAndStartsNoEngine() {
        #expect(HapticLifecycle(isSupported: false).step == .unavailable)

        let engine = HapticEngine(isSupported: false)
        engine.prepare()
        for pattern in HapticPattern.allCases {
            engine.play(pattern)
            engine.beginLive(pattern)
            engine.updateLive(intensity: 1, sharpness: 1)
            engine.endLive()
        }
        #expect(!engine.isSupported)
    }

    @Test func everyPatternFileLoadsAtFullAndAtLowStrength() throws {
        for pattern in HapticPattern.allCases {
            for strength in [1.0, 0.25] {
                _ = try pattern.pattern(strength: strength)
            }
        }
    }
}
#endif
