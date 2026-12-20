import SwiftUI

#if os(iOS)
import UIKit
#endif

/// One switch for each sensor the product reads, for a `Form` or a `List`.
/// A sensor this device lacks says so, and its switch does nothing. A sensor that is on shows its live value
/// under its switch, and stops when the switch goes off or the row leaves the screen.
struct SensorsSection: View {
    var body: some View {
        Section {
            ForEach(Sensor.all) { sensor in
                SensorRow(sensor: sensor)
            }
        } header: {
            Text("Sensors")
        } footer: {
            Text("Each sensor is off until you turn it on.")
        }
    }
}

/// A sensor's switch, and under it the reading while the switch is on.
private struct SensorRow: View {
    let sensor: Sensor
    @Environment(SensorSwitches.self) private var switches
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let isOnThisDevice = sensor.isOnThisDevice()
        let reader = switches.reader(for: sensor)
        Toggle(
            isOn: Binding(
                get: { switches.isOn(sensor) },
                set: { switches.turn(sensor, on: $0) }
            )
        ) {
            Label {
                Text(sensor.name)
                Text(isOnThisDevice ? sensor.purpose : LocalizedStringResource("Not on this device"))
            } icon: {
                Image(systemName: sensor.symbol)
            }
        }
        .disabled(!isOnThisDevice)
        // The reader runs only while the row is on screen and the app is not in the background. These handlers are how
        // it stops when the person leaves, and how a switch that was on at launch starts again without asking.
        // An inactive app keeps reading, because the system's permission prompt makes the app inactive: stopping then
        // would cancel the reading that asked.
        .onAppear { reader?.screenChanged(isVisible: true, switchIsOn: switches.isOn(sensor)) }
        .onDisappear { reader?.screenChanged(isVisible: false, switchIsOn: switches.isOn(sensor)) }
        .onChange(of: scenePhase) { _, phase in
            reader?.screenChanged(isVisible: phase != .background, switchIsOn: switches.isOn(sensor))
        }
        if let reader, switches.isOn(sensor) {
            SensorReadout(sensor: sensor, reader: reader)
        }
    }
}

/// The live value, or what is in the way. It is a view of its own, so a new reading redraws only this and not the row.
private struct SensorReadout: View {
    let sensor: Sensor
    let reader: SensorReader
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap(4)) {
            switch reader.state {
            case .off:
                EmptyView()
            case .asking:
                Text("Waiting for your answer.").foregroundStyle(.secondary)
            case .needsPermission:
                Text("Needs your permission to start.").foregroundStyle(.secondary)
                Button("Allow") { reader.retry() }
            case .waiting:
                Text("Waiting for the first reading.").foregroundStyle(.secondary)
            case .reading(let text):
                LiveText(name: sensor.name, text: text, calm: reader.spoken ?? text)
            case .denied:
                Text("Not allowed. Turn it on for \(Product.name) in Settings.").foregroundStyle(.secondary)
                if let url = SensorSettings.url(for: sensor) {
                    Button("Open Settings") { openURL(url) }
                }
            case .restricted:
                Text("Your device's settings do not allow this.").foregroundStyle(.secondary)
            case .notAvailable:
                Text("Not on this device").foregroundStyle(.secondary)
            case .failed:
                Text("Stopped reading.").foregroundStyle(.secondary)
                Button("Try Again") { reader.retry() }
            }
            if case .reading = reader.state, let note = sensor.note {
                Text(note).themeFont(.footnote).foregroundStyle(.secondary)
            }
            if let accessory = sensor.live?.accessory {
                accessory(reader)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The words and numbers of a reading. Sighted people see the live text. VoiceOver reads one element whose value is
/// the calmer copy, so a number that changes four times a second does not keep interrupting it. The element has the
/// trait for a value that updates often, and the buttons next to it stay separate elements.
private struct LiveText: View {
    let name: LocalizedStringResource
    let text: SensorText
    let calm: SensorText

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap(2)) {
            Text(verbatim: text.words).themeFont(.headline)
            if !text.numbers.isEmpty {
                Text(verbatim: text.numbers).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
        .accessibilityValue(Text(verbatim: calm.spoken))
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Where the person allows a sensor again after saying no: the app's page in Settings on iPhone and iPad, and the
/// Privacy pane in System Settings on Mac. Apple Watch has no link to open, so the row says where to look.
enum SensorSettings {
    static func url(for sensor: Sensor) -> URL? {
        #if os(iOS)
        return URL(string: UIApplication.openSettingsURLString)
        #elseif os(macOS)
        let pane = ["microphone": "Privacy_Microphone", "location": "Privacy_LocationServices"][sensor.id, default: "Privacy"]
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")
        #else
        return nil
        #endif
    }
}

#Preview {
    Form { SensorsSection() }
        .environment(SensorSwitches())
}
