import Foundation

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let locationPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let location = Sensor(
        id: "location",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: locationPurpose
    ) {
        // Every device this app runs on can find where it is. Location Services being off is the
        // permission path's job, not this one's.
        true
    }
}
