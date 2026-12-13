#if os(visionOS)
import ARKit
#endif

extension Sensor {
    /// {{SENSOR_READS}}
    static let surroundings = Sensor(id: "surroundings", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        #if os(visionOS)
        WorldTrackingProvider.isSupported
        #else
        false
        #endif
    }
}
