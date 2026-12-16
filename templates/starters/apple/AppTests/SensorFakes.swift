#if SENSORS
import Foundation
import os

@testable import {{TEST_HOST_NAME}}

/// A sensor with no hardware. A test sends the readings and counts what the reader did.
///
/// `liveStreams` is the number of streams that were opened and have not ended. A sensor that is stopped has none, so
/// a test reads it to tell a stopped sensor from one that is still running.
final class FakeSensorSource: SensorSource {
    /// What the system says before the person has answered.
    var accessNow: SensorAccess
    /// What the system says after the permission prompt.
    var afterAsking: SensorAccess
    /// How many times the permission prompt was shown.
    private(set) var asked = 0
    /// How many times a stream was opened, which is how many times the hardware was started.
    private(set) var started = 0
    private var continuations: [AsyncStream<SensorEvent<Int>>.Continuation] = []
    private let running = OSAllocatedUnfairLock(initialState: 0)

    init(access: SensorAccess = .allowed, afterAsking: SensorAccess = .allowed) {
        accessNow = access
        self.afterAsking = afterAsking
    }

    var liveStreams: Int { running.withLock { $0 } }

    func access() -> SensorAccess { accessNow }

    func requestAccess() async -> SensorAccess {
        asked += 1
        accessNow = afterAsking
        return afterAsking
    }

    func events() -> AsyncStream<SensorEvent<Int>> {
        started += 1
        let running = running
        return AsyncStream { continuation in
            running.withLock { $0 += 1 }
            continuation.onTermination = { _ in running.withLock { $0 -= 1 } }
            continuations.append(continuation)
        }
    }

    func describe(_ value: Int, in locale: Locale) -> SensorText {
        SensorText(words: "Level \(value)", numbers: value.formatted(.number.locale(locale)))
    }

    /// Hands the reader a reading, as the hardware would.
    func send(_ value: Int) {
        for continuation in continuations { continuation.yield(.reading(Reading(value))) }
    }
}

/// What a person relies on, each as a function that returns nil when it holds and a sentence when it does not.
/// `SensorsTests` runs them in the app's tests, and `tests/sensors/` runs the same ones against planted faults.
enum SensorChecks {
    private static func reader(_ fake: FakeSensorSource) -> SensorReader {
        let reader = SensorReader(fake, locale: Locale(identifier: "en_US"))
        reader.screenChanged(isVisible: true, switchIsOn: false)
        return reader
    }

    /// Turning the switch off ends the stream, and a reading that arrives after that does not show.
    static func theSwitchStopsTheSensor() async -> String? {
        let fake = FakeSensorSource()
        let reader = reader(fake)
        reader.switchTurned(on: true)
        guard await settle(until: { fake.liveStreams == 1 }) else { return "the sensor did not start when the switch went on" }
        fake.send(1)
        guard await settle(until: { reader.state != .waiting }) else { return "a reading did not show" }

        reader.switchTurned(on: false)
        if reader.state != .off { return "the row still showed a reading after the switch went off" }
        guard await settle(until: { fake.liveStreams == 0 }) else { return "the stream was still open after the switch went off" }
        fake.send(2)
        await drain()
        return reader.state == .off ? nil : "a reading that came after the switch went off was shown"
    }

    /// Leaving the screen ends the stream, and coming back starts it again without a second prompt.
    static func leavingTheScreenStopsTheSensor() async -> String? {
        let fake = FakeSensorSource()
        let reader = reader(fake)
        reader.switchTurned(on: true)
        guard await settle(until: { fake.liveStreams == 1 }) else { return "the sensor did not start when the switch went on" }

        reader.screenChanged(isVisible: false, switchIsOn: true)
        guard await settle(until: { fake.liveStreams == 0 }) else { return "the stream was still open after the row left the screen" }
        reader.screenChanged(isVisible: true, switchIsOn: true)
        guard await settle(until: { fake.liveStreams == 1 }) else { return "the sensor did not start again when the row came back" }
        return fake.asked == 0 ? nil : "the person was asked again when the row came back"
    }

    /// Nothing asks for permission until the switch goes on: not when the reader is made, not when the row shows with the
    /// switch off, and not when a switch that was on at launch shows its row. Then the switch asks once.
    static func nothingAsksBeforeTheSwitch() async -> String? {
        let fake = FakeSensorSource(access: .notAsked)
        let reader = SensorReader(fake, locale: Locale(identifier: "en_US"))
        reader.screenChanged(isVisible: true, switchIsOn: false)
        await drain()
        if fake.asked != 0 || fake.started != 0 { return "the row asked or started with the switch off" }

        reader.screenChanged(isVisible: true, switchIsOn: true)
        await drain()
        if fake.asked != 0 || fake.started != 0 { return "a switch that was on at launch asked before anyone tapped" }
        if reader.state != .needsPermission { return "a switch that was on at launch showed \(reader.state), not a way to allow it" }

        reader.switchTurned(on: true)
        guard await settle(until: { fake.liveStreams == 1 }) else { return "the sensor did not start after the person allowed it" }
        return fake.asked == 1 ? nil : "the person was asked \(fake.asked) times, not once"
    }

    /// A sensor that is denied, restricted, or missing starts no hardware and says so, and so does one the person just
    /// said no to. The row stays and the app keeps working.
    static func aSensorThatCannotBeReadStartsNothing() async -> String? {
        let cases: [(SensorAccess, SensorState)] = [(.denied, .denied), (.restricted, .restricted), (.notAvailable, .notAvailable)]
        for (access, expected) in cases {
            let fake = FakeSensorSource(access: access)
            let reader = reader(fake)
            reader.switchTurned(on: true)
            await drain()
            if reader.state != expected { return "\(access) showed \(reader.state)" }
            if fake.asked != 0 || fake.started != 0 { return "\(access) asked or started the hardware" }
        }

        let fake = FakeSensorSource(access: .notAsked, afterAsking: .denied)
        let reader = reader(fake)
        reader.switchTurned(on: true)
        guard await settle(until: { reader.state == .denied }) else { return "a no to the prompt did not show as denied" }
        return fake.started == 0 ? nil : "the hardware started after the person said no"
    }

    /// Erase Everything ends every stream and forgets the switches.
    static func eraseStopsEveryReader() async -> String? {
        let fake = FakeSensorSource()
        let sensor = Sensor(
            id: "fake", name: "Fake", symbol: "questionmark", purpose: "A test.",
            live: SensorLive(makeReader: { SensorReader(fake, locale: Locale(identifier: "en_US")) })
        ) { true }
        let defaults = UserDefaults(suiteName: "sensors-\(UUID().uuidString)")!
        let switches = SensorSwitches(store: defaults)
        switches.reader(for: sensor)?.screenChanged(isVisible: true, switchIsOn: false)
        switches.turn(sensor, on: true)
        guard await settle(until: { fake.liveStreams == 1 }) else { return "the sensor did not start when the switch went on" }

        switches.erase()
        guard await settle(until: { fake.liveStreams == 0 }) else { return "the stream was still open after Erase Everything" }
        return SensorSwitches(store: defaults).isOn(sensor) ? "a switch survived Erase Everything" : nil
    }
}

/// Lets the main actor run until `condition` holds, for at most a second. Returns whether it held.
func settle(until condition: () -> Bool) async -> Bool {
    for _ in 0..<1000 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(1))
    }
    return condition()
}

/// Lets everything that is ready run, for a check that asserts nothing happened.
func drain() async {
    for _ in 0..<50 { await Task.yield() }
    try? await Task.sleep(for: .milliseconds(5))
}
#endif
