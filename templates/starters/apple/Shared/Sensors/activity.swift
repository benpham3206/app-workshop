#if canImport(CoreMotion)
import CoreMotion
#endif

extension Sensor {
    /// {{SENSOR_READS}}
    static let activity = Sensor(id: "activity", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        #if os(iOS) || os(watchOS)
        CMMotionActivityManager.isActivityAvailable() || CMPedometer.isStepCountingAvailable()
        #else
        false
        #endif
    }
}
