#if MODULE_ALARMS
#if os(iOS)
import AlarmKit
import SwiftUI
import os

/// Whether the app may ring alarms. AlarmKit asks once, with the sentence in `NSAlarmKitUsageDescription`.
enum AlarmAccess: Equatable {
    case unknown, notAsked, allowed, denied
}

enum AlarmFailure: Equatable {
    /// The system holds a limited number of alarms, and the app is at it.
    case limit
    case failed
}

/// A timer and an alarm that ring through the Silent switch and a Focus, drawn on the Lock Screen and in the Dynamic Island.
///
/// Apple's AlarmKit (Scheduling an alarm with AlarmKit, read 2026-12-15) schedules the alarm, and the system rings it. The
/// widget extension draws its countdown (`Widgets/AlarmLiveActivity.swift`). The app owns the controls: start, pause,
/// resume, stop, and cancel. The system keeps the alarms, so nothing here is saved but two preferences.
@Observable
final class AlarmShelf {
    static let shared = AlarmShelf()

    private(set) var access = AlarmAccess.unknown
    private(set) var alarms: [Alarm] = []
    private(set) var failure: AlarmFailure?
    /// When each running timer that this launch started rings, and how long each paused one has left. The system does not
    /// say, so the app keeps it to show the countdown. A timer from an earlier launch shows its state in words instead.
    private(set) var ends: [Alarm.ID: Date] = [:]
    private var left: [Alarm.ID: TimeInterval] = [:]

    /// How the last timer or alarm ended, for the button that set it.
    var lastEnd: ActionEnd {
        guard access == .allowed else {
            return .failed(
                String(localized: "Alarms are off for \(Product.name). The timer and alarm start once you allow them. The app works the same without them."))
        }
        switch failure {
        case nil: return .done
        case .limit?:
            return .failed(String(localized: "The system holds only so many alarms, and this app has reached it. Cancel one, then try again."))
        case .failed?: return .failed(String(localized: "That alarm could not be set. Try again."))
        }
    }
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "alarms")
    private let titleTimer: LocalizedStringResource = "Timer"
    private let titleAlarm: LocalizedStringResource = "Alarm"
    private let titlePaused: LocalizedStringResource = "Paused"
    private let pause: LocalizedStringResource = "Pause"
    private let resume: LocalizedStringResource = "Resume"
    private let again: LocalizedStringResource = "Repeat"
    private let stop: LocalizedStringResource = "Stop"

    private var manager: AlarmManager { .shared }

    // MARK: Reading

    func refresh() async {
        access =
            switch manager.authorizationState {
            case .authorized: .allowed
            case .denied: .denied
            case .notDetermined: .notAsked
            @unknown default: .denied
            }
        alarms = (try? manager.alarms) ?? []
    }

    /// Keeps `alarms` right while a window is open, including when one rings or the person stops it on the Lock Screen.
    func watch() async {
        for await current in manager.alarmUpdates { alarms = current }
    }

    // MARK: Starting

    /// Counts down this many minutes, then rings.
    func startTimer(minutes: Int, label: String?) async {
        guard await mayRing() else { return }
        failure = nil
        let length = TimeInterval(minutes * 60)
        let configuration = AlarmManager.AlarmConfiguration<AlarmData>.timer(
            duration: length, attributes: attributes(title: titleTimer, label: label))
        do {
            let id = UUID()
            _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
            ends[id] = .now.addingTimeInterval(length)
        } catch {
            fail(error)
        }
        await refresh()
    }

    /// Rings at this time, once or every day.
    func setAlarm(minute: Int, daily: Bool, label: String?) async {
        guard await mayRing() else { return }
        let time = Alarm.Schedule.Relative.Time(hour: minute / 60, minute: minute % 60)
        let days: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        let schedule = Alarm.Schedule.relative(.init(time: time, repeats: daily ? .weekly(days) : .never))
        failure = nil
        let configuration = AlarmManager.AlarmConfiguration<AlarmData>.alarm(
            schedule: schedule, attributes: attributes(title: titleAlarm, label: label))
        do {
            _ = try await AlarmManager.shared.schedule(id: UUID(), configuration: configuration)
        } catch {
            fail(error)
        }
        await refresh()
    }

    private func fail(_ error: any Error) {
        if let error = error as? AlarmManager.AlarmError, error == .maximumLimitReached {
            failure = .limit
        } else {
            Self.log.error("Schedule alarm failed. \(error.localizedDescription, privacy: .private)")
            failure = .failed
        }
    }

    /// Asks the first time. A person who says no keeps the screen, which says how to allow it.
    private func mayRing() async -> Bool {
        await refresh()
        switch access {
        case .allowed:
            return true
        case .denied:
            return false
        case .notAsked, .unknown:
            _ = try? await AlarmManager.shared.requestAuthorization()
            await refresh()
            return access == .allowed
        }
    }

    private func attributes(title: LocalizedStringResource, label: String?) -> AlarmAttributes<AlarmData> {
        let pauseButton = AlarmButton(text: pause, textColor: .accentColor, systemImageName: "pause.fill")
        let resumeButton = AlarmButton(text: resume, textColor: .accentColor, systemImageName: "play.fill")
        let repeatButton = AlarmButton(text: again, textColor: .accentColor, systemImageName: "repeat")
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: title, secondaryButton: repeatButton, secondaryButtonBehavior: .countdown)
        } else {
            // Before 26.1 the alert also names its stop button.
            let stopButton = AlarmButton(text: stop, textColor: .accentColor, systemImageName: "stop.fill")
            alert = AlarmPresentation.Alert(
                title: title, stopButton: stopButton, secondaryButton: repeatButton, secondaryButtonBehavior: .countdown)
        }
        let presentation = AlarmPresentation(
            alert: alert, countdown: AlarmPresentation.Countdown(title: title, pauseButton: pauseButton),
            paused: AlarmPresentation.Paused(title: titlePaused, resumeButton: resumeButton))
        return AlarmAttributes(presentation: presentation, metadata: AlarmData(label: label), tintColor: .accentColor)
    }

    // MARK: Controls

    func pause(_ alarm: Alarm) {
        act { try manager.pause(id: alarm.id) }
        if let end = ends.removeValue(forKey: alarm.id) { left[alarm.id] = end.timeIntervalSinceNow }
    }
    func resume(_ alarm: Alarm) {
        act { try manager.resume(id: alarm.id) }
        if let rest = left.removeValue(forKey: alarm.id) { ends[alarm.id] = .now.addingTimeInterval(rest) }
    }
    func stop(_ alarm: Alarm) { act { try manager.stop(id: alarm.id) }; forget(alarm) }
    func cancel(_ alarm: Alarm) { act { try manager.cancel(id: alarm.id) }; forget(alarm) }

    private func forget(_ alarm: Alarm) {
        ends[alarm.id] = nil
        left[alarm.id] = nil
    }

    private func act(_ change: () throws -> Void) {
        do { try change() } catch { Self.log.error("Alarm control failed. \(error.localizedDescription, privacy: .private)") }
        Task { await refresh() }
    }

    // MARK: Erase Everything

    /// Cancels every alarm and timer the app set.
    func erase() async {
        for alarm in (try? manager.alarms) ?? [] { try? manager.cancel(id: alarm.id) }
        alarms = []
        failure = nil
        ends = [:]
        left = [:]
    }
}
#endif
#endif
