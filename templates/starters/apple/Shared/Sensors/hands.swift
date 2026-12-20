import Foundation

#if os(visionOS)
import ARKit
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let handsPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let hands = Sensor(
        id: "hands",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: handsPurpose
    ) {
        #if os(visionOS)
        HandTrackingProvider.isSupported
        #else
        false
        #endif
    }
}
