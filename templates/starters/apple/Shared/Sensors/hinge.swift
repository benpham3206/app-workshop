import Foundation

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let hingePurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let hinge = Sensor(
        id: "hinge",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: hingePurpose
    ) {
        // No call says whether a device folds. An iPhone that does not fold never sends a hinge
        // change, so its switch turns on and nothing arrives.
        #if os(iOS)
        if #available(iOS 27.1, *) { true } else { false }
        #else
        false
        #endif
    }
}
