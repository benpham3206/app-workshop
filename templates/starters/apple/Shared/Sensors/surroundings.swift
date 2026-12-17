import Foundation

#if os(visionOS)
import ARKit
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let surroundingsPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let surroundings = Sensor(
        id: "surroundings",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: surroundingsPurpose
    ) {
        #if os(visionOS)
        WorldTrackingProvider.isSupported
        #else
        false
        #endif
    }
}
