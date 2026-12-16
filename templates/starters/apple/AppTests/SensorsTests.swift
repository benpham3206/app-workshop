#if SENSORS
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// A sensor reads only while its switch is on and its row is on screen, asks for permission only when the switch goes
/// on, and gives the hardware back the moment either ends. These tests use a fake source, so none of them needs a
/// device, a permission, or a sensor.
struct SensorsTests {
    private let us = Locale(identifier: "en_US")
    private let germany = Locale(identifier: "de_DE")
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A reader for the fake, with its row on screen and its switch still off.
    private func reader(_ fake: FakeSensorSource) -> SensorReader {
        let reader = SensorReader(fake, locale: us)
        reader.screenChanged(isVisible: true, switchIsOn: false)
        return reader
    }

    // MARK: Values

    @Test func readingsShowInTheOrderTheyArrive() async {
        let fake = FakeSensorSource()
        let reader = reader(fake)
        reader.switchTurned(on: true)
        #expect(await settle { fake.liveStreams == 1 })
        #expect(reader.state == .waiting)

        for (index, value) in [1, 2, 3].enumerated() {
            fake.send(value, at: start.addingTimeInterval(Double(index)))
            #expect(await settle { reader.words == "Level \(value)" })
        }
        guard case .reading(let text) = reader.state else {
            Issue.record("the row should show a reading")
            return
        }
        #expect(text == SensorText(words: "Level 3", numbers: "3"))
    }

    @Test func aReadingOlderThanTheOneOnScreenIsDropped() async {
        let fake = FakeSensorSource()
        let reader = reader(fake)
        reader.switchTurned(on: true)
        #expect(await settle { fake.liveStreams == 1 })

        fake.send(5, at: start.addingTimeInterval(10))
        #expect(await settle { reader.words == "Level 5" })
        fake.send(4, at: start)
        await drain()
        #expect(reader.words == "Level 5", "a late reading must not move the screen back")
        fake.send(6, at: start.addingTimeInterval(11))
        #expect(await settle { reader.words == "Level 6" })
    }

    @Test func voiceOverGetsACalmerUpdateThanTheScreen() async {
        let fake = FakeSensorSource()
        let reader = reader(fake)
        reader.switchTurned(on: true)
        #expect(await settle { fake.liveStreams == 1 })

        // Ten readings in under a second: the screen follows each, the spoken copy says the first.
        for value in 1...10 {
            fake.send(value, at: start.addingTimeInterval(Double(value) / 10))
        }
        #expect(await settle { reader.words == "Level 10" })
        #expect(reader.spoken?.words == "Level 1")

        // Two seconds after the first one it is time to say the newest.
        fake.send(11, at: start.addingTimeInterval(1 + SensorReader.spokenEvery))
        #expect(await settle { reader.spoken?.words == "Level 11" })
    }

    // MARK: Stopping

    @Test func turningTheSwitchOffStopsTheSensorAtOnce() async {
        let fake = FakeSensorSource()
        let reader = reader(fake)
        reader.switchTurned(on: true)
        #expect(await settle { fake.liveStreams == 1 })
        fake.send(1)
        #expect(await settle { reader.words == "Level 1" })

        reader.switchTurned(on: false)
        #expect(reader.state == .off, "the row stops showing a value in the same turn")
        #expect(reader.spoken == nil)
        #expect(await settle { fake.liveStreams == 0 }, "the hardware must stop")

        fake.send(2)
        await drain()
        #expect(reader.state == .off, "a reading after the switch went off must not show")
    }

    @Test func leavingTheScreenStopsTheSensorAndComingBackStartsItAgain() async {
        let fake = FakeSensorSource()
        let reader = reader(fake)
        reader.switchTurned(on: true)
        #expect(await settle { fake.liveStreams == 1 })

        reader.screenChanged(isVisible: false, switchIsOn: true)
        #expect(reader.state == .off)
        #expect(await settle { fake.liveStreams == 0 }, "a row that is gone must not keep the hardware on")

        reader.screenChanged(isVisible: true, switchIsOn: true)
        #expect(await settle { fake.liveStreams == 1 })
        #expect(fake.started == 2)
        #expect(fake.asked == 0, "the second start needs no prompt")
    }

    @Test func erasingEverythingStopsEveryReader() async {
        let fake = FakeSensorSource()
        let sensor = Sensor(
            id: "fake", name: "Fake", symbol: "questionmark", purpose: "A test.",
            live: SensorLive(makeReader: { SensorReader(fake, locale: us) })
        ) { true }
        let defaults = UserDefaults(suiteName: "sensors-\(UUID().uuidString)")!
        let switches = SensorSwitches(store: defaults)
        let reader = try! #require(switches.reader(for: sensor))
        reader.screenChanged(isVisible: true, switchIsOn: false)

        switches.turn(sensor, on: true)
        #expect(await settle { fake.liveStreams == 1 })
        #expect(switches.isOn(sensor))
        #expect(SensorSwitches(store: defaults).isOn(sensor), "the switch is kept")

        switches.erase()
        #expect(reader.state == .off)
        #expect(await settle { fake.liveStreams == 0 })
        #expect(!switches.isOn(sensor))
        #expect(!SensorSwitches(store: defaults).isOn(sensor), "the choice is gone")
    }

    @Test func aStreamThatEndsOnItsOwnShowsItAndTryAgainStartsIt() async {
        let fake = FakeSensorSource()
        let reader = reader(fake)
        reader.switchTurned(on: true)
        #expect(await settle { fake.liveStreams == 1 })

        fake.finish()
        #expect(await settle { reader.state == .failed })
        #expect(fake.liveStreams == 0)

        reader.retry()
        #expect(await settle { fake.liveStreams == 1 })
        #expect(reader.state == .waiting)
    }

    // MARK: Permission

    @Test func nothingAsksUntilTheSwitchGoesOn() async {
        let fake = FakeSensorSource(access: .notAsked)
        let reader = SensorReader(fake, locale: us)
        #expect(reader.state == .off)
        #expect(fake.asked == 0 && fake.started == 0, "making a reader asks nothing")

        reader.screenChanged(isVisible: true, switchIsOn: false)
        await drain()
        #expect(fake.asked == 0 && fake.started == 0, "showing the row with the switch off asks nothing")

        reader.switchTurned(on: true)
        #expect(await settle { reader.state == .waiting })
        #expect(fake.asked == 1)
        #expect(await settle { fake.liveStreams == 1 })
    }

    @Test func aSwitchThatWasOnBeforeLaunchWaitsForAnAnswerInsteadOfAsking() async {
        let fake = FakeSensorSource(access: .notAsked)
        let reader = SensorReader(fake, locale: us)

        reader.screenChanged(isVisible: true, switchIsOn: true)
        await drain()
        #expect(reader.state == .needsPermission)
        #expect(fake.asked == 0 && fake.started == 0, "the prompt belongs to a tap, not to a launch")

        reader.retry()
        #expect(await settle { fake.liveStreams == 1 })
        #expect(fake.asked == 1)
    }

    @Test func noToThePromptShowsHowToAllowItAndStartsNothing() async {
        let fake = FakeSensorSource(access: .notAsked, afterAsking: .denied)
        let reader = reader(fake)

        reader.switchTurned(on: true)
        #expect(await settle { reader.state == .denied })
        #expect(fake.asked == 1)
        #expect(fake.started == 0, "the hardware never starts without a yes")
        #expect(fake.liveStreams == 0)
    }

    @Test func aPermissionThatIsAlreadyDeniedShowsAtOnceWithoutAsking() async {
        let fake = FakeSensorSource(access: .denied)
        let reader = reader(fake)

        reader.switchTurned(on: true)
        #expect(reader.state == .denied)
        await drain()
        #expect(fake.asked == 0 && fake.started == 0)
    }

    @Test func restrictedIsNotThePersonsToChange() async {
        let before = FakeSensorSource(access: .restricted)
        let beforeReader = reader(before)
        beforeReader.switchTurned(on: true)
        #expect(beforeReader.state == .restricted)

        let after = FakeSensorSource(access: .notAsked, afterAsking: .restricted)
        let afterReader = reader(after)
        afterReader.switchTurned(on: true)
        #expect(await settle { afterReader.state == .restricted })
        await drain()
        #expect(before.started == 0 && after.started == 0)
    }

    @Test func aDeviceWithoutTheHardwareSaysSoAndStartsNothing() async {
        let before = FakeSensorSource(access: .notAvailable)
        let beforeReader = reader(before)
        beforeReader.switchTurned(on: true)
        #expect(beforeReader.state == .notAvailable)

        let after = FakeSensorSource(access: .notAsked, afterAsking: .notAvailable)
        let afterReader = reader(after)
        afterReader.switchTurned(on: true)
        #expect(await settle { afterReader.state == .notAvailable })
        await drain()
        #expect(before.started == 0 && after.started == 0)
    }

    @Test func aPermissionTakenBackWhileReadingStopsTheStream() async {
        let fake = FakeSensorSource()
        let reader = reader(fake)
        reader.switchTurned(on: true)
        #expect(await settle { fake.liveStreams == 1 })
        fake.send(1)
        #expect(await settle { reader.words == "Level 1" })

        fake.send(access: .denied)
        #expect(await settle { reader.state == .denied })
        #expect(await settle { fake.liveStreams == 0 })
    }

    // MARK: Words and numbers

    @Test func lengthSpeedAndPressureUseTheRegionsOwnUnits() {
        let american = SensorFormat.length(1000, in: us)
        #expect(american.contains("ft"), "\(american)")
        let german = SensorFormat.length(1000, in: germany)
        #expect(german.contains("km"), "\(german)")
        #expect(!german.contains("ft"))

        #expect(SensorFormat.speed(5, in: us).contains("mph"))
        #expect(SensorFormat.speed(5, in: germany).contains("km/h"))
        #expect(SensorFormat.pressure(101.325, in: us).contains("inHg"))
        #expect(SensorFormat.pressure(101.325, in: germany).contains("hPa"))
    }

    @Test func numbersUseTheRegionsSeparators() {
        #expect(SensorFormat.count(12_345, in: us) == "12,345")
        #expect(SensorFormat.count(12_345, in: germany) == "12.345")
        #expect(SensorFormat.decibels(-47, in: us).hasSuffix("dB"))
        #expect(SensorFormat.angle(90.4, in: us).contains("90"))
        // A decimal comma, not a point, where the region writes one.
        #expect(SensorFormat.pressure(101.325, in: germany).contains(","))
        #expect(SensorFormat.pressure(101.325, in: us).contains("."))
    }

    @Test func spokenTextJoinsWordsAndNumbersAndSkipsEmptyNumbers() {
        #expect(SensorText(words: "Walking", numbers: "2 steps").spoken.hasPrefix("Walking"))
        #expect(SensorText(words: "Walking", numbers: "2 steps").spoken.contains("2 steps"))
        #expect(SensorText(words: "Still").spoken == "Still")
    }

    @Test func soundLevelIsRelativeToFullScaleAndNeverBelowTheFloor() {
        #expect(SoundLevel.decibels(rootMeanSquare: 0) == SoundLevel.floor, "silence is the floor, not minus infinity")
        #expect(SoundLevel.decibels(rootMeanSquare: 1) == 0)
        #expect(SoundLevel.decibels(rootMeanSquare: 4) == 0, "a level above full scale reads as full scale")
        #expect(abs(SoundLevel.decibels(rootMeanSquare: 0.5) - -6.02) < 0.01)
        #expect(SoundLevel.decibels(rootMeanSquare: 1e-9) == SoundLevel.floor)
        let none: [Float] = []
        #expect(none.withUnsafeBufferPointer { SoundLevel.rootMeanSquare($0) } == 0)
        let square: [Float] = [0.5, -0.5, 0.5, -0.5]
        #expect(abs(square.withUnsafeBufferPointer { SoundLevel.rootMeanSquare($0) } - 0.5) < 1e-9)
    }
}
#endif
