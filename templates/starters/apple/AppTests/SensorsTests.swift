#if SENSORS
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// A sensor reads only while its switch is on and its row is on screen, asks for permission only when the switch goes on, and
/// gives the hardware back the moment either ends. A fake source stands in, so it needs no device and no permission.
struct SensorsTests {
    @Test func aSensorAsksAndRunsOnlyWhileItsSwitchIsOnAndItsRowIsOnScreen() async {
        for check in [SensorChecks.nothingAsksBeforeTheSwitch, SensorChecks.leavingTheScreenStopsTheSensor, SensorChecks.eraseStopsEveryReader] {
            let why = await check()
            #expect(why == nil, Comment(rawValue: why ?? ""))
        }
    }
}
#endif
