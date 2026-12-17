import Foundation

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let accessoriesPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let accessories = Sensor(
        id: "accessories",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: accessoriesPurpose
    ) {
        // Every device this app runs on has Bluetooth. Asking the Bluetooth manager would show the
        // permission prompt, which waits until the person turns this on.
        true
    }
}
