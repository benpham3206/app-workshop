import Foundation

// The runner for the sensor reader: `stream` and `permission`. `tests/generation/test_sensors_core.py` compiles and runs it.
//
//   sensors-runner stream       a sensor that is switched off, left behind, or erased leaves no stream open
//   sensors-runner permission   nothing asks for permission until the switch goes on
//
// It prints `ok NAME` or `FAIL NAME: WHY` for each check, and exits 1 when any failed.

let us = Locale(identifier: "en_US")

/// A reader for the fake, with its row on screen and its switch off.
func reader(_ fake: FakeSensorSource) -> SensorReader {
    let reader = SensorReader(fake, locale: us)
    reader.screenChanged(isVisible: true, switchIsOn: false)
    return reader
}

func streamChecks() async -> [(String, String?)] {
    var results: [(String, String?)] = []

    do {
        let fake = FakeSensorSource()
        let reader = reader(fake)
        reader.switchTurned(on: true)
        guard await settle(until: { fake.liveStreams == 1 }) else {
            return [("a-stream-opens-with-the-switch", "the stream did not open when the switch went on")]
        }
        reader.switchTurned(on: false)
        let closed = await settle(until: { fake.liveStreams == 0 })
        results.append(("a-stream-ends-with-the-switch", closed ? nil : "the stream was still open after the switch went off"))
    }

    do {
        let fake = FakeSensorSource()
        let reader = reader(fake)
        reader.switchTurned(on: true)
        _ = await settle(until: { fake.liveStreams == 1 })
        reader.screenChanged(isVisible: false, switchIsOn: true)
        let closed = await settle(until: { fake.liveStreams == 0 })
        results.append(("a-stream-ends-when-the-row-leaves", closed ? nil : "the stream was still open after the row left the screen"))
    }

    do {
        let fake = FakeSensorSource()
        let sensor = Sensor(
            id: "fake", name: "Fake", symbol: "questionmark", purpose: "A test.",
            live: SensorLive(makeReader: { SensorReader(fake, locale: us) })
        ) { true }
        let switches = SensorSwitches(store: UserDefaults(suiteName: "sensors-\(UUID().uuidString)")!)
        switches.reader(for: sensor)?.screenChanged(isVisible: true, switchIsOn: false)
        switches.turn(sensor, on: true)
        _ = await settle(until: { fake.liveStreams == 1 })
        switches.erase()
        let closed = await settle(until: { fake.liveStreams == 0 })
        results.append(("a-stream-ends-when-everything-is-erased", closed ? nil : "the stream was still open after Erase Everything"))
    }
    return results
}

func permissionChecks() async -> [(String, String?)] {
    var results: [(String, String?)] = []

    do {
        let fake = FakeSensorSource(access: .notAsked)
        let reader = SensorReader(fake, locale: us)
        reader.screenChanged(isVisible: true, switchIsOn: false)
        await drain()
        let quiet = fake.asked == 0 && fake.started == 0
        results.append(("nothing-asks-while-the-switch-is-off", quiet ? nil : "asked \(fake.asked) times with the switch off"))
    }

    do {
        let fake = FakeSensorSource(access: .notAsked)
        let reader = SensorReader(fake, locale: us)
        reader.screenChanged(isVisible: true, switchIsOn: true)
        await drain()
        let quiet = fake.asked == 0 && fake.started == 0 && reader.state == .needsPermission
        results.append(("a-saved-switch-does-not-ask-at-launch", quiet ? nil : "asked \(fake.asked) times for a switch that was on at launch"))
    }

    do {
        let fake = FakeSensorSource(access: .notAsked)
        let reader = reader(fake)
        reader.switchTurned(on: true)
        _ = await settle(until: { fake.liveStreams == 1 })
        results.append(("the-switch-asks-once", fake.asked == 1 ? nil : "asked \(fake.asked) times, not once, when the switch went on"))
    }

    do {
        let fake = FakeSensorSource(access: .notAsked, afterAsking: .denied)
        let reader = reader(fake)
        reader.switchTurned(on: true)
        _ = await settle(until: { reader.state == .denied })
        let none = fake.started == 0 && reader.state == .denied
        results.append(("a-no-starts-nothing", none ? nil : "the sensor started after the person said no"))
    }
    return results
}

let arguments = CommandLine.arguments.dropFirst()
let results: [(String, String?)]
switch arguments.first {
case "stream": results = await streamChecks()
case "permission": results = await permissionChecks()
default:
    FileHandle.standardError.write(Data("usage: sensors-runner stream|permission\n".utf8))
    exit(2)
}
var failed = 0
for (name, problem) in results {
    if let problem {
        failed += 1
        print("FAIL \(name): \(problem)")
    } else {
        print("ok \(name)")
    }
}
exit(failed == 0 ? 0 : 1)
