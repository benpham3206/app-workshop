#if SENSORS
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// A sensor reads only while its switch is on and its row is on screen, asks for permission only when the switch goes
/// on, and gives the hardware back the moment either ends. Each test runs one check from `SensorChecks` against a fake
/// source, so none of them needs a device, a permission, or a sensor.
struct SensorsTests {
    private func pass(_ check: () async -> String?) async {
        let why = await check()
        #expect(why == nil, Comment(rawValue: why ?? ""))
    }

    @Test func turningTheSwitchOffStopsTheSensorAtOnce() async {
        await pass(SensorChecks.theSwitchStopsTheSensor)
    }

    @Test func leavingTheScreenStopsTheSensor() async {
        await pass(SensorChecks.leavingTheScreenStopsTheSensor)
    }

    @Test func nothingAsksUntilTheSwitchGoesOn() async {
        await pass(SensorChecks.nothingAsksBeforeTheSwitch)
    }

    @Test func aSensorThatCannotBeReadStartsNothing() async {
        await pass(SensorChecks.aSensorThatCannotBeReadStartsNothing)
    }

    @Test func eraseEverythingStopsEveryReader() async {
        await pass(SensorChecks.eraseStopsEveryReader)
    }
}
#endif
