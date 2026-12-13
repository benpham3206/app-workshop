#if os(visionOS)
import ARKit
#endif

extension Sensor {
    /// {{SENSOR_READS}}
    static let hands = Sensor(id: "hands", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        #if os(visionOS)
        HandTrackingProvider.isSupported
        #else
        false
        #endif
    }
}
