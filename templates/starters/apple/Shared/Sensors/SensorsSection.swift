import SwiftUI

/// One switch for each sensor the product reads, for a `Form` or a `List`.
/// A sensor this device lacks says so, and its switch does nothing.
struct SensorsSection: View {
    @Environment(SensorSwitches.self) private var switches

    var body: some View {
        Section {
            ForEach(Sensor.all) { sensor in
                let isOnThisDevice = sensor.isOnThisDevice()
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
            }
        } header: {
            Text("Sensors")
        } footer: {
            Text("Each sensor is off until you turn it on.")
        }
    }
}

#Preview {
    Form { SensorsSection() }
        .environment(SensorSwitches())
}
