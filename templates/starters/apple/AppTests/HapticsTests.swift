#if MODULE_HAPTICS
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// A device with no haptic motor, such as an iPad or a Mac, must never be asked to start an engine.
struct HapticsTests {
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
}
#endif
