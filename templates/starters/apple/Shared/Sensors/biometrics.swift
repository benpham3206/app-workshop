import Foundation

#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let biometricsPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let biometrics = Sensor(
        id: "biometrics",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: biometricsPurpose
    ) {
        #if os(iOS) || os(macOS) || os(visionOS)
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        #else
        false
        #endif
    }
}
