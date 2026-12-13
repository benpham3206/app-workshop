#if os(iOS)
import CoreNFC
#endif

extension Sensor {
    /// {{SENSOR_READS}}
    static let nfc = Sensor(id: "nfc", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        #if os(iOS)
        NFCNDEFReaderSession.readingAvailable
        #else
        false
        #endif
    }
}
