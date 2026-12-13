#if canImport(NearbyInteraction)
import NearbyInteraction
#endif

extension Sensor {
    /// {{SENSOR_READS}}
    static let nearby = Sensor(id: "nearby", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        #if os(iOS) || os(watchOS)
        NISession.deviceCapabilities.supportsPreciseDistanceMeasurement
        #else
        false
        #endif
    }
}
