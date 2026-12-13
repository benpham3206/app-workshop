#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

extension Sensor {
    /// {{SENSOR_READS}}
    static let biometrics = Sensor(id: "biometrics", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        #if os(iOS) || os(macOS) || os(visionOS)
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        #else
        false
        #endif
    }
}
