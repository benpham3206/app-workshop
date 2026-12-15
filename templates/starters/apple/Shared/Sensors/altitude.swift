import Foundation

#if canImport(CoreMotion)
import CoreMotion
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let altitudePurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let altitude = Sensor(
        id: "altitude",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: altitudePurpose
    ) {
        #if os(iOS) || os(watchOS)
        CMAltimeter.isRelativeAltitudeAvailable()
        #else
        false
        #endif
    }
}
