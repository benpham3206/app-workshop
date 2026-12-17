#if MODULE_ALARMS
#if os(iOS)
import AlarmKit
import SwiftUI

/// The row in Settings that opens the timer and alarm.
struct AlarmsSection: View {
    @State private var shows = false

    var body: some View {
        Section {
            Button {
                shows = true
            } label: {
                Label("Timer and Alarm", systemImage: "alarm")
            }
            .foregroundStyle(.primary)
            .sheet(isPresented: $shows) { NavigationStack { AlarmsScreen() } }
        }
    }
}

/// A timer and an alarm that ring through Silent and a Focus. The first one asks for permission. After a no, this screen says
/// how to allow it, and the rest of the app goes on working.
struct AlarmsScreen: View {
    private let shelf = AlarmShelf.shared
    @AppStorage(Store.Key.alarmsMinutes) private var minutes = 10
    @AppStorage(Store.Key.alarmsShowLabel) private var showsLabel = false
    @State private var label = ""
    @State private var alarmMinute = 7 * 60
    @State private var daily = false
    @State private var timersStarted = 0
    @State private var alarmsSet = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            if shelf.access == .denied {
                Section {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Button("Allow Alarms in Settings") { openURL(url) }
                    }
                } footer: {
                    Text("Alarms are off for \(Product.name). The timer and alarm start once you allow them. The app works the same without them.")
                }
            }
            Section("Timer") {
                Stepper(value: $minutes, in: AlarmFeel.lengths) {
                    LabeledContent("Length") {
                        Text(Duration.seconds(minutes * 60), format: .units(allowed: [.minutes], width: .wide))
                    }
                }
                Button("Start Timer") {
                    Task {
                        await shelf.startTimer(minutes: minutes, label: shownLabel)
                        if shelf.took { timersStarted += 1 }
                    }
                }
            }
            Section("Alarm") {
                DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                Toggle("Every Day", isOn: $daily)
                Button("Set Alarm") {
                    Task {
                        await shelf.setAlarm(minute: alarmMinute, daily: daily, label: shownLabel)
                        if shelf.took { alarmsSet += 1 }
                    }
                }
            }
            Section {
                Toggle("Show a Label on the Lock Screen", isOn: $showsLabel)
                if showsLabel { TextField("Label", text: $label) }
            } footer: {
                Text("They ring through Silent and a Focus. The Lock Screen says \"Timer\" or \"Alarm\", and shows your label only when you turn this on.")
            }
            if let failure = shelf.failure {
                Section {
                    Text(
                        failure == .limit
                            ? "The system holds only so many alarms, and this app has reached it. Cancel one, then try again."
                            : "That alarm could not be set. Try again.")
                }
            }
            if !shelf.alarms.isEmpty {
                Section("Running") {
                    ForEach(shelf.alarms) { alarm in AlarmRow(alarm: alarm, shelf: shelf) }
                }
            }
        }
        .navigationTitle("Timer and Alarm")
        .navigationBarTitleDisplayMode(.inline)
        .formStyle(.grouped)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        .task { await shelf.refresh() }
        .task { await shelf.watch() }
        .modifier(AlarmFeel(minutes: minutes, timersStarted: timersStarted, alarmsSet: alarmsSet, failure: shelf.failure))
    }

    private var shownLabel: String? { AlarmLabel.shown(label, allowed: showsLabel) }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(from: DateComponents(hour: alarmMinute / 60, minute: alarmMinute % 60)) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            alarmMinute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}

/// What the screen feels like. The Running list can be below the fold, so a press on Start Timer or Set Alarm would seem to
/// do nothing without a haptic, and the same goes for a refusal. The length ticks at each step and lands firmer at either
/// end, where the stepper stops.
private struct AlarmFeel: ViewModifier {
    static let lengths = 1...180
    let minutes: Int
    let timersStarted: Int
    let alarmsSet: Int
    let failure: AlarmFailure?

    func body(content: Content) -> some View {
        #if MODULE_HAPTICS
        content
            .haptic(.picked, trigger: minutes) { _, new in new != Self.lengths.lowerBound && new != Self.lengths.upperBound }
            .haptic(.reachedMinimum, trigger: minutes) { _, new in new == Self.lengths.lowerBound }
            .haptic(.reachedMaximum, trigger: minutes) { _, new in new == Self.lengths.upperBound }
            .haptic(.started, trigger: timersStarted)
            .haptic(.succeeded, trigger: alarmsSet)
            .haptic(.failed, trigger: failure) { _, new in new != nil }
        #else
        content
            .sensoryFeedback(.selection, trigger: minutes)
            .sensoryFeedback(.impact(weight: .medium), trigger: timersStarted)
            .sensoryFeedback(.success, trigger: alarmsSet)
            .sensoryFeedback(.error, trigger: failure) { _, new in new != nil }
        #endif
    }
}

/// One alarm or timer the system holds, with the controls its state allows.
private struct AlarmRow: View {
    let alarm: Alarm
    let shelf: AlarmShelf

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                Text(state).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            switch alarm.state {
            case .countdown:
                Button("Pause") { shelf.pause(alarm) }
            case .paused:
                Button("Resume") { shelf.resume(alarm) }
            case .alerting:
                Button("Stop") { shelf.stop(alarm) }
            default:
                EmptyView()
            }
            Button("Cancel", role: .destructive) { shelf.cancel(alarm) }
        }
        .buttonStyle(.borderless)
    }

    private var title: LocalizedStringResource {
        if case .relative(let relative) = alarm.schedule {
            let time = Calendar.current.date(from: DateComponents(hour: relative.time.hour, minute: relative.time.minute)) ?? .now
            return "Alarm at \(time, format: .dateTime.hour().minute())"
        }
        return alarm.countdownDuration?.preAlert != nil ? "Timer" : "Alarm"
    }

    private var state: LocalizedStringResource {
        switch alarm.state {
        case .scheduled: "Waiting"
        case .countdown: "Counting down"
        case .paused: "Paused"
        case .alerting: "Ringing"
        @unknown default: "Waiting"
        }
    }
}
#endif
#endif
