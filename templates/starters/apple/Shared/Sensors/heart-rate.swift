#if canImport(HealthKit)
import HealthKit
#endif

extension Sensor {
    /// {{SENSOR_READS}}
    static let heartRate = Sensor(id: "heart-rate", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        #if canImport(HealthKit)
        HKHealthStore.isHealthDataAvailable()
        #else
        false
        #endif
    }
}
