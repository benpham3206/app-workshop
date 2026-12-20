#if MODULE_NOTIFICATIONS
import SwiftUI

/// The row in Settings that opens the one screen where a person chooses what may reach them and how.
struct NoticesSection: View {
    private let notifier = Notifier.shared
    @State private var shows = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Section {
            Button {
                shows = true
            } label: {
                LabeledContent {
                    Text(notifier.settings.on.isEmpty ? "Off" : "On")
                } label: {
                    Label("Notifications", systemImage: "bell")
                }
            }
            .foregroundStyle(.primary)
            .sheet(isPresented: $shows) {
                NavigationStack { NoticesScreen() }
                    #if os(macOS)
                .frame(minWidth: 460, minHeight: 560)
                    #endif
            }
            // Runs when the row appears, and again when the app comes back from Settings.
            .task(id: scenePhase) { await notifier.refresh() }
        }
    }
}

/// Each reason the app may reach a person has its own switch, in plain words. Turning the first one on asks for permission.
/// After a no, this screen says how to allow it, and the rest of the app goes on working.
struct NoticesScreen: View {
    private let notifier = Notifier.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            permission
            Section {
                ForEach(NoticeKind.all) { kind in kindRows(kind) }
            } header: {
                Text("Reach Me")
            } footer: {
                if !notifier.lostPlace.isEmpty {
                    Text("The system holds 64 notifications at a time, so the soonest ones are kept. These lost their place: \(lost).")
                }
            }
            Section {
                ForEach(NoticeStyle.all) { style in
                    Toggle(isOn: switchFor(style.id)) {
                        Label {
                            VStack(alignment: .leading) {
                                Text(style.title)
                                Text(style.detail).themeFont(.footnote).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: style.symbol)
                        }
                    }
                }
            } header: {
                Text("How a Finished Result Looks")
            } footer: {
                Text("These change the notification for When a Result Is Ready. A style on its own sends nothing.")
            }
            Section {
                Toggle("Show Result Names", isOn: setting(\.showsNames))
                Toggle("Start Quietly", isOn: setting(\.startsQuietly))
                    .disabled(notifier.status != .notAsked && notifier.status != .unknown)
            } header: {
                Text("Lock Screen")
            } footer: {
                Text(
                    "A locked screen says \"A result is ready.\" Turn on Show Result Names and it shows the result's own words. Start Quietly asks for no permission: notifications go to Notification Center until you keep them. It applies to the first switch you turn on."
                )
            }
            #if MODULE_NOTIFICATIONS_APNS
            Section {
                LabeledContent("Server Notifications") {
                    Text(pushState)
                }
            } footer: {
                Text("A server can send a notification only after the app is registered with Apple. This needs the Push Notifications capability.")
            }
            #endif
            Section {
            } footer: {
                Text("To silence these in a Focus, open Settings, then Focus, then add this app as a filter.")
            }
        }
        .navigationTitle("Notifications")
        #if !os(macOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(role: .close) { dismiss() }
            }
        }
        .task { await notifier.refresh() }
    }

    // MARK: Permission

    @ViewBuilder
    private var permission: some View {
        switch notifier.status {
        case .denied:
            Section {
                if let url = Notifier.settingsURL {
                    Button("Allow Notifications in Settings") { openURL(url) }
                }
            } footer: {
                Text(
                    "Notifications are off for \(Product.name). Your choices below are kept, and they start once you allow them. The app works the same without them."
                )
            }
        case .quiet:
            Section {
            } footer: {
                Text("Notifications arrive quietly in Notification Center. Open one there to keep it or turn it off.")
            }
        case .unknown, .notAsked, .allowed:
            EmptyView()
        }
    }

    // MARK: A kind and what it needs

    @ViewBuilder
    private func kindRows(_ kind: NoticeKind) -> some View {
        Toggle(isOn: switchFor(kind.id)) {
            Label {
                VStack(alignment: .leading) {
                    Text(kind.title)
                    Text(kind.detail).themeFont(.footnote).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: kind.symbol)
            }
        }
        if notifier.settings.isOn(kind.id) {
            switch kind.control {
            case .none:
                EmptyView()
            case .time:
                DatePicker("Time", selection: time(\.dailyMinute), displayedComponents: .hourAndMinute)
            case .weekdayAndTime:
                Picker("Day", selection: setting(\.weekday)) {
                    ForEach(1...7, id: \.self) { day in Text(Calendar.current.weekdaySymbols[day - 1]).tag(day) }
                }
                DatePicker("Time", selection: time(\.weeklyMinute), displayedComponents: .hourAndMinute)
            case .dateAndTime:
                DatePicker("When", selection: onceDate, in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                if let date = notifier.settings.onceAt, date <= .now {
                    Text("That time has passed. Pick a new one to start it again.").themeFont(.footnote).foregroundStyle(.secondary)
                }
            case .minutes:
                Stepper(value: setting(\.delayMinutes), in: 1...240, step: 5) {
                    LabeledContent("Wait") {
                        Text(Duration.seconds(notifier.settings.delayMinutes * 60), format: .units(allowed: [.minutes], width: .wide))
                    }
                }
            case .place:
                #if SENSORS && os(iOS)
                PlaceRows()
                #endif
                EmptyView()
            }
        }
    }

    #if MODULE_NOTIFICATIONS_APNS
    private var pushState: LocalizedStringResource {
        switch Push.shared.state {
        case .notRegistered: "Not Registered"
        case .registered: "Registered"
        case .failed: "Could Not Register"
        }
    }
    #endif

    private var lost: String {
        notifier.lostPlace.compactMap { id in NoticeKind.find(id).map { String(localized: $0.title) } }
            .formatted(.list(type: .and))
    }

    // MARK: Bindings that save and schedule

    private func switchFor(_ id: String) -> Binding<Bool> {
        Binding {
            notifier.settings.isOn(id)
        } set: { isOn in
            Task {
                await notifier.update {
                    $0.turn(id, on: isOn)
                    // The one-time reminder starts at nine tomorrow, so turning it on has something to schedule.
                    if id == "once", isOn, $0.onceAt == nil { $0.onceAt = Self.tomorrowMorning }
                }
            }
        }
    }

    private func setting<Value>(_ path: WritableKeyPath<NoticeSettings, Value>) -> Binding<Value> {
        Binding {
            notifier.settings[keyPath: path]
        } set: { value in
            Task { await notifier.update { $0[keyPath: path] = value } }
        }
    }

    private func time(_ path: WritableKeyPath<NoticeSettings, Int>) -> Binding<Date> {
        Binding {
            let minute = notifier.settings[keyPath: path]
            return Calendar.current.date(from: DateComponents(hour: minute / 60, minute: minute % 60)) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            Task { await notifier.update { $0[keyPath: path] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0) } }
        }
    }

    private var onceDate: Binding<Date> {
        Binding {
            notifier.settings.onceAt ?? Self.tomorrowMorning
        } set: { date in
            Task { await notifier.update { $0.onceAt = date } }
        }
    }

    private static var tomorrowMorning: Date {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
        return Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }
}

// MARK: The window's part

extension View {
    /// Connects a window to the notifications owner: it answers taps and replies, tells the owner when a result finishes or
    /// fails, and keeps the schedule right when the app comes forward or the clock or time zone changes.
    func notifies(task: FirstTask, selection: Binding<Entry.ID?>, query: Binding<String>) -> some View {
        modifier(NoticeWiring(task: task, selection: selection, query: query))
    }
}

private struct NoticeWiring: ViewModifier {
    let task: FirstTask
    @Binding var selection: Entry.ID?
    @Binding var query: String
    private let notifier = Notifier.shared
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task {
                notifier.attach(exists: { task.entry($0) != nil }, rename: { task.rename($0, to: $1) })
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { Task { await notifier.becameActive() } } else { notifier.wentAway() }
            }
            .onChange(of: task.finished) { old, new in
                guard new > old, let entry = task.entries.first else { return }
                Task { await notifier.happened(.finished(entry)) }
            }
            .onChange(of: task.phase) { _, phase in
                if phase == .failed { Task { await notifier.happened(.failed) } }
            }
            // A result opened from a notification is shown even when the search field would hide it.
            .onChange(of: notifier.opening, initial: true) { _, id in
                guard let id else { return }
                notifier.opening = nil
                query = ""
                selection = id
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                Task { await notifier.clockChanged() }
            }
            .alert("That result is gone.", isPresented: gone) {
                Button("OK") {}
            } message: {
                Text("It was removed after the notification was sent.")
            }
    }

    private var gone: Binding<Bool> {
        Binding {
            notifier.goneNotice
        } set: {
            notifier.goneNotice = $0
        }
    }
}

#if SENSORS && os(iOS)
/// Sets the place, or lets it go. The place is where the person is when they tap, and nothing is asked before that.
private struct PlaceRows: View {
    private let notifier = Notifier.shared
    @State private var finding = false
    @State private var failed = false

    var body: some View {
        if notifier.settings.place != nil {
            Text("A place is set.").foregroundStyle(.secondary)
        }
        Button {
            finding = true
            failed = false
            Task {
                let place = await PlaceTrigger.here()
                await notifier.update { if let place { $0.place = place } }
                failed = place == nil
                finding = false
            }
        } label: {
            HStack {
                Text("Use My Current Location")
                if finding {  // allow motion-conditional: The progress indicator answers the press immediately.
                    Spacer()
                    ThemeLoading()
                }
            }
        }
        .disabled(finding)
        if notifier.settings.place != nil {
            ActionButton("Forget This Place", role: .destructive, ended: "Forgotten") {
                await notifier.update { $0.place = nil }
                return .done
            }
        }
        Group {
            if failed {
                Text("Your location could not be found. Allow Location for this app in Settings, then try again.")
                    .themeFont(.footnote).foregroundStyle(.secondary)
            }
        }
        .phaseMotion(value: failed)
    }
}
#endif
#endif
