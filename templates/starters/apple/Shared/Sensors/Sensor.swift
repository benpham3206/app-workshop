import Foundation
import Observation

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
    /// Whether this device has the sensor.
    let isOnThisDevice: @MainActor () -> Bool

    // The workshop writes this list on one line, so the formatter leaves it alone.
    // swift-format-ignore
    static let all: [Sensor] = [{{SENSOR_LIST}}]
}

/// Which sensors the person has turned on. Every sensor starts off.
///
/// Nothing in this file starts a sensor. Code that reads one asks `isOn` first and stops when
/// the answer changes, so a switch that is off means no reading and no permission prompt.
@Observable
final class SensorSwitches {
    private static let key = Store.Key.sensorsOn
    private let store: UserDefaults
    private(set) var on: Set<String>

    init(store: UserDefaults = .standard) {
        self.store = store
        on = Set(store.stringArray(forKey: Self.key) ?? [])
    }

    func isOn(_ sensor: Sensor) -> Bool {
        on.contains(sensor.id) && sensor.isOnThisDevice()
    }

    func turn(_ sensor: Sensor, on isOn: Bool) {
        if isOn { on.insert(sensor.id) } else { on.remove(sensor.id) }
        store.set(on.sorted(), forKey: Self.key)
    }

    /// Turns every sensor off and forgets the choices.
    func erase() {
        on = []
        store.removeObject(forKey: Self.key)
    }
}
