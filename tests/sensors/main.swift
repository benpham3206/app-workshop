import Foundation

// The runner for the sensor reader. `tests/generation/test_sensors_core.py` compiles it with the reader and the fake
// source, and runs the same checks `SensorsTests` runs in the app (`SensorChecks`, in AppTests/SensorFakes.swift).
//
// It prints `ok NAME` or `FAIL NAME: WHY` for each check, and exits 1 when any failed.

let checks: [(String, () async -> String?)] = [
    ("the-switch-stops-the-sensor", SensorChecks.theSwitchStopsTheSensor),
    ("leaving-the-screen-stops-the-sensor", SensorChecks.leavingTheScreenStopsTheSensor),
    ("nothing-asks-before-the-switch", SensorChecks.nothingAsksBeforeTheSwitch),
    ("a-sensor-that-cannot-be-read-starts-nothing", SensorChecks.aSensorThatCannotBeReadStartsNothing),
    ("erase-stops-every-reader", SensorChecks.eraseStopsEveryReader),
]

var failed = 0
for (name, check) in checks {
    if let problem = await check() {
        failed += 1
        print("FAIL \(name): \(problem)")
    } else {
        print("ok \(name)")
    }
}
exit(failed == 0 ? 0 : 1)
