#if canImport(CoreMotion)
import CoreMotion
#endif

extension Sensor {
    /// {{SENSOR_READS}}
    static let altitude = Sensor(id: "altitude", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        #if os(iOS) || os(watchOS)
        CMAltimeter.isRelativeAltitudeAvailable()
        #else
        false
        #endif
    }
}
