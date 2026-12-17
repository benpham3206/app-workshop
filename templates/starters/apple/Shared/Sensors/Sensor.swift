import Foundation
import Observation
import SwiftUI
import Synchronization

/// A device sensor this product reads. `product.json` names each sensor with the reason, and
/// the workshop writes `Sensor.all` and one file per sensor from it. A sensor that
/// `product.json` does not name has no code here, no Info.plist key, and no permission prompt.
struct Sensor: Identifiable {
    let id: String
    let name: LocalizedStringResource
    /// An SF Symbol name.
    let symbol: String
    /// Why this product reads the sensor. The permission prompt shows the same words.
    let purpose: LocalizedStringResource
    /// A line under the live value that says what the number means or what to expect. Nil for none.
    let note: LocalizedStringResource?
    /// How the sensor gives readings. Nil for a sensor that has no reader yet.
    let live: SensorLive?
    /// Whether this device has the sensor.
    let isOnThisDevice: @MainActor () -> Bool

    init(
        id: String, name: LocalizedStringResource, symbol: String, purpose: LocalizedStringResource,
        note: LocalizedStringResource? = nil, live: SensorLive? = nil,
        isOnThisDevice: @escaping @MainActor () -> Bool
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.purpose = purpose
        self.note = note
        self.live = live
        self.isOnThisDevice = isOnThisDevice
    }

    // The workshop writes this list on one line, so the formatter leaves it alone.
    // swift-format-ignore
    static let all: [Sensor] = [{{SENSOR_LIST}}]
}

/// Which sensors the person has turned on. Every sensor starts off.
///
/// Nothing in this file starts a sensor at launch. A reader starts when its switch is on and its row is on
/// screen, and it stops when either one ends, so a switch that is off means no reading and no permission prompt.
@Observable
final class SensorSwitches {
    private static let key = Store.Key.sensorsOn
    private let store: UserDefaults
    private(set) var on: Set<String>
    @ObservationIgnored private var readers: [String: SensorReader] = [:]

    init(store: UserDefaults = .standard) {
        self.store = store
        on = Set(store.stringArray(forKey: Self.key) ?? [])
    }

    func isOn(_ sensor: Sensor) -> Bool {
        on.contains(sensor.id) && sensor.isOnThisDevice()
    }

    /// The sensor's reader, made the first time a row asks. Nil for a sensor with no reader.
    func reader(for sensor: Sensor) -> SensorReader? {
        if let reader = readers[sensor.id] { return reader }
        guard let reader = sensor.live?.makeReader() else { return nil }
        readers[sensor.id] = reader
        return reader
    }

    func turn(_ sensor: Sensor, on isOn: Bool) {
        if isOn { on.insert(sensor.id) } else { on.remove(sensor.id) }
        store.set(on.sorted(), forKey: Self.key)
        reader(for: sensor)?.switchTurned(on: isOn)
    }

    /// Turns every sensor off and forgets the choices.
    func erase() {
        for reader in readers.values { reader.switchTurned(on: false) }
        on = []
        store.removeObject(forKey: Self.key)
    }
}

/// What another part of the app is doing with a sensor, so that the row in Settings keeps its hands off.
nonisolated enum SensorUse {
    private static let taken = Atomic<Bool>(false)

    /// A recording has the microphone. The row would change the app's one audio session under it, and end it on leaving.
    static var microphoneIsTaken: Bool {
        get { taken.load(ordering: .sequentiallyConsistent) }
        set { taken.store(newValue, ordering: .sequentiallyConsistent) }
    }
}

// MARK: - Readings

/// A value and the moment it was read.
nonisolated struct Reading<Value: Sendable>: Sendable {
    let value: Value
    let at: Date

    /// Stamp a reading with `Date.now`. A sensor's own clock counts from boot, and reading the boot time is
    /// a required-reason API that the privacy manifest would have to explain.
    init(_ value: Value, at: Date = .now) {
        self.value = value
        self.at = at
    }
}

extension Reading: Equatable where Value: Equatable {}

/// What the system says about a person's permission, and about the hardware.
nonisolated enum SensorAccess: Sendable, Equatable {
    /// The person has not been asked.
    case notAsked
    case allowed
    /// The person said no, or took the permission back in Settings.
    case denied
    /// The device's settings or its owner's policy forbid it, and the person cannot change that here.
    case restricted
    /// This device has no such hardware.
    case notAvailable
}

/// What a sensor's stream hands over: a reading, or a change in the permission while it runs.
nonisolated enum SensorEvent<Value: Sendable>: Sendable {
    case reading(Reading<Value>)
    /// The permission or the hardware changed while the stream ran. Only a denied, restricted, or
    /// not-available answer stops the reader; an allowed one changes nothing.
    case access(SensorAccess)
}

/// A framework's sensor, in the one shape the settings row reads.
///
/// The contract of `events()`: the hardware starts when it is called, and it stops when the stream ends, whether the
/// task that reads it was cancelled, the reader dropped it, or the source finished it. Set that up with
/// `continuation.onTermination`. A source that keeps running after its stream ends drains the battery.
protocol SensorSource {
    associatedtype Value: Sendable

    /// What the system says now, without asking.
    func access() -> SensorAccess

    /// Shows the system's permission prompt. The reader calls it only after the person turned the switch on.
    /// A framework that asks when its first reading is requested, such as Core Motion, returns `.allowed` here and
    /// sends `.access(.denied)` through the stream if the person says no.
    func requestAccess() async -> SensorAccess

    func events() -> AsyncStream<SensorEvent<Value>>

    /// The value in words and numbers for this person's region.
    func describe(_ value: Value, in locale: Locale) -> SensorText
}

/// A reading in words and in numbers, as the settings row shows it.
nonisolated struct SensorText: Equatable, Sendable {
    /// What it means in a few words, such as "Walking".
    var words: String
    /// The numbers behind it, in the person's units, such as "2,340 steps, 1.6 km". Empty when there are none.
    var numbers = ""

    /// One sentence for VoiceOver.
    var spoken: String {
        numbers.isEmpty ? words : [words, numbers].formatted(.list(type: .and, width: .narrow))
    }
}

/// What the row of one sensor is showing.
///
/// Code that switches over it names every case and has no `default`, so a new state fails the build until each place
/// has an answer.
enum SensorState: Equatable {
    /// The switch is off, or the row is not on screen. Nothing runs.
    case off
    /// The system's permission prompt is up.
    case asking
    /// The switch is on, the person has not been asked on this device, and nothing asks until they tap Allow.
    case needsPermission
    /// Running, with no reading yet.
    case waiting
    case reading(SensorText)
    case denied
    case restricted
    case notAvailable
    /// The stream ended on its own.
    case failed
}

/// One sensor's live reading, from the switch to the screen.
///
/// The reader owns the single task that reads the sensor's stream. `stop` cancels it, which ends the stream, which
/// stops the hardware. Everything that must stop a sensor goes through there: the switch going off, the row leaving
/// the screen, the app leaving the foreground, and Erase Everything.
@Observable
final class SensorReader {
    private(set) var state = SensorState.off
    /// A calmer copy of the latest reading for VoiceOver, changed at most once every `spokenEvery` seconds.
    /// A number that changes four times a second is a stream of interruptions when it is read aloud.
    private(set) var spoken: SensorText?

    static let spokenEvery: TimeInterval = 2

    private enum Update {
        case reading(SensorText, Date)
        case access(SensorAccess)
    }

    @ObservationIgnored private let access: () -> SensorAccess
    @ObservationIgnored private let request: () async -> SensorAccess
    @ObservationIgnored private let consume: (@escaping (Update) -> Void) async -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Counts each start and stop, so an old task that finishes late cannot change the state of a newer one.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isOn = false
    @ObservationIgnored private var isOnScreen = false
    @ObservationIgnored private var latestAt: Date?
    @ObservationIgnored private var spokenAt: Date?

    init<Source: SensorSource>(_ source: Source, locale: Locale = .autoupdatingCurrent) {
        access = { source.access() }
        request = { await source.requestAccess() }
        consume = { deliver in
            for await event in source.events() {
                switch event {
                case .reading(let reading):
                    deliver(.reading(source.describe(reading.value, in: locale), reading.at))
                case .access(let access):
                    deliver(.access(access))
                }
            }
        }
    }

    /// The person turned the switch on or off. Turning it on asks for permission when the person has not decided.
    func switchTurned(on: Bool) {
        isOn = on
        reconcile(asking: on)
    }

    /// The row came on screen or left it, or the app came to the foreground or went away. `switchIsOn` is the saved
    /// switch, so a switch that was on at launch starts reading when its row shows, and never asks.
    func screenChanged(isVisible: Bool, switchIsOn: Bool) {
        isOnScreen = isVisible
        isOn = switchIsOn
        reconcile(asking: false)
    }

    /// The person tapped Allow, or Try Again.
    func retry() {
        guard isOn, isOnScreen, task == nil else { return }
        begin(asking: true)
    }

    private func reconcile(asking: Bool) {
        if isOn && isOnScreen {
            if task == nil { begin(asking: asking) }
        } else {
            stopReading()
            state = .off
        }
    }

    private func begin(asking: Bool) {
        let now = access()
        switch now {
        case .notAsked where !asking:
            state = .needsPermission
            return
        case .denied:
            state = .denied
            return
        case .restricted:
            state = .restricted
            return
        case .notAvailable:
            state = .notAvailable
            return
        case .notAsked, .allowed:
            break
        }
        generation += 1
        let mine = generation
        state = now == .notAsked ? .asking : .waiting
        task = Task { await run(mine, asking: now == .notAsked) }
    }

    private func run(_ mine: Int, asking: Bool) async {
        if asking {
            let answer = await request()
            guard mine == generation else { return }
            switch answer {
            case .denied:
                end(mine, .denied)
                return
            case .restricted:
                end(mine, .restricted)
                return
            case .notAvailable:
                end(mine, .notAvailable)
                return
            case .notAsked, .allowed:
                break
            }
            state = .waiting
        }
        await consume { [weak self] update in self?.receive(update, mine) }
        // The stream ended. Cancelling the task ends it too, and then the generation has moved on.
        end(mine, .failed)
    }

    private func end(_ mine: Int, _ final: SensorState) {
        guard mine == generation else { return }
        task = nil
        state = final
    }

    private func receive(_ update: Update, _ mine: Int) {
        guard mine == generation else { return }
        switch update {
        case .reading(let text, let at):
            // A reading older than the one on screen arrived late. It is not newer, so it is dropped.
            if let latestAt, at < latestAt { return }
            latestAt = at
            state = .reading(text)
            if spokenAt.map({ at.timeIntervalSince($0) >= Self.spokenEvery }) ?? true {
                spoken = text
                spokenAt = at
            }
        case .access(let access):
            switch access {
            case .denied:
                stopReading()
                state = .denied
            case .restricted:
                stopReading()
                state = .restricted
            case .notAvailable:
                stopReading()
                state = .notAvailable
            case .notAsked, .allowed: break
            }
        }
    }

    /// The one way a reading ends. Cancelling the task ends its stream, and the stream's end stops the hardware.
    private func stopReading() {
        generation += 1
        task?.cancel()
        task = nil
        latestAt = nil
        spokenAt = nil
        spoken = nil
    }
}

/// How a sensor gives its readings to the settings row.
struct SensorLive {
    /// Makes the reader once, the first time the row needs it.
    let makeReader: @MainActor () -> SensorReader
    /// A view that goes under the live value, for a sensor that needs one: the hinge reads through a view
    /// modifier, and Location offers the system's location button.
    var accessory: (@MainActor (SensorReader) -> AnyView)?
}

// MARK: - Words and numbers

/// Numbers with units for the person's region. Each function takes the locale, so a test can ask for two.
///
/// Length, speed, and pressure use the locale's own unit: feet and miles in the United States, meters and
/// kilometers in most other places. Foundation has no unit for decibels or for steps, so those are numbers that the
/// person's locale formats.
nonisolated enum SensorFormat {
    static func length(_ meters: Double, in locale: Locale = .autoupdatingCurrent) -> String {
        Measurement(value: meters, unit: UnitLength.meters).formatted(
            Measurement<UnitLength>.FormatStyle(
                width: .abbreviated, locale: locale, usage: .general, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    static func speed(_ metersPerSecond: Double, in locale: Locale = .autoupdatingCurrent) -> String {
        Measurement(value: metersPerSecond, unit: UnitSpeed.metersPerSecond).formatted(
            Measurement<UnitSpeed>.FormatStyle(
                width: .abbreviated, locale: locale, usage: .general, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    static func pressure(_ kilopascals: Double, in locale: Locale = .autoupdatingCurrent) -> String {
        Measurement(value: kilopascals, unit: UnitPressure.kilopascals).formatted(
            Measurement<UnitPressure>.FormatStyle(
                width: .abbreviated, locale: locale, usage: .barometric, numberFormatStyle: .number.precision(.fractionLength(0...2))))
    }

    static func angle(_ degrees: Double, in locale: Locale = .autoupdatingCurrent) -> String {
        Measurement(value: degrees, unit: UnitAngle.degrees).formatted(
            Measurement<UnitAngle>.FormatStyle(
                width: .narrow, locale: locale, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    /// A latitude or a longitude, without its sign. Four decimals are about 11 meters, and one is about 11 kilometers,
    /// which is all an approximate location can say.
    static func coordinate(_ degrees: Double, isApproximate: Bool, in locale: Locale = .autoupdatingCurrent) -> String {
        Measurement(value: abs(degrees), unit: UnitAngle.degrees).formatted(
            Measurement<UnitAngle>.FormatStyle(
                width: .narrow, locale: locale, usage: .asProvided,
                numberFormatStyle: .number.precision(.fractionLength(isApproximate ? 1 : 4))))
    }

    static func decibels(_ level: Double, in locale: Locale = .autoupdatingCurrent) -> String {
        "\(level.formatted(.number.precision(.fractionLength(0)).locale(locale))) dB"
    }

    static func count(_ number: Int, in locale: Locale = .autoupdatingCurrent) -> String {
        number.formatted(.number.locale(locale))
    }
}

/// The level of a sound, from the root mean square of a buffer of samples, and nothing else.
///
/// The microphone reader calls this once for each buffer and drops the buffer. It keeps no sample and writes no file.
nonisolated enum SoundLevel {
    /// The quietest level the reader shows. Silence reads as this, never as minus infinity.
    static let floor = -90.0

    /// Decibels relative to full scale: 0 is the loudest sound the microphone can take, and everything else is below it.
    /// This is not a sound pressure level. A phone's microphone is not calibrated for that.
    static func decibels(rootMeanSquare: Double) -> Double {
        guard rootMeanSquare > 0 else { return floor }
        return max(floor, min(0, 20 * log10(rootMeanSquare)))
    }

    static func rootMeanSquare(_ samples: UnsafeBufferPointer<Float>) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum = 0.0
        for sample in samples { sum += Double(sample) * Double(sample) }
        return (sum / Double(samples.count)).squareRoot()
    }
}
