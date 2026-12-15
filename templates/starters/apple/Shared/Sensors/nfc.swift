import Foundation

#if os(iOS)
import CoreNFC
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let nfcPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let nfc = Sensor(
        id: "nfc",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: nfcPurpose
    ) {
        #if os(iOS)
        NFCNDEFReaderSession.readingAvailable
        #else
        false
        #endif
    }
}
