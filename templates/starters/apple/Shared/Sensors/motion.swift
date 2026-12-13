#if canImport(CoreMotion)
import CoreMotion
#endif

extension Sensor {
    /// {{SENSOR_READS}}
    static let motion = Sensor(id: "motion", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        #if os(iOS) || os(watchOS)
        CMMotionManager().isDeviceMotionAvailable
        #else
        false
        #endif
    }
}
