import Foundation

#if canImport(NearbyInteraction)
import NearbyInteraction
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let nearbyPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let nearby = Sensor(
        id: "nearby",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: nearbyPurpose
    ) {
        #if os(iOS) || os(watchOS)
        NISession.deviceCapabilities.supportsPreciseDistanceMeasurement
        #else
        false
        #endif
    }
}
