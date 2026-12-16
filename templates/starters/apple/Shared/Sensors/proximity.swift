import Foundation

#if os(iOS)
import UIKit
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let proximityPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let proximity = Sensor(
        id: "proximity",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: proximityPurpose,
        note: "The screen can go dark while something covers the top of the phone.",
        live: SensorLive(makeReader: { SensorReader(ProximitySource()) })
    ) {
        #if os(iOS)
        // Apple's test for a proximity sensor: ask for monitoring and see whether the device agrees.
        let device = UIDevice.current
        let wasOn = device.isProximityMonitoringEnabled
        device.isProximityMonitoringEnabled = true
        defer { device.isProximityMonitoringEnabled = wasOn }
        return device.isProximityMonitoringEnabled
        #else
        false
        #endif
    }
}

struct ProximityValue: Equatable, Sendable {
    /// True while something is close to the sensor on the front of the phone, such as a face or a pocket.
    var isClose: Bool
}

/// Whether something is close to the front of the phone, from UIKit's proximity monitoring.
///
/// Rate: none to choose. The sensor reports a change, not a stream: one reading when monitoring starts and another
/// each time the answer flips, through `UIDevice.proximityStateDidChangeNotification` (UIDevice.h, read 2026-12-15).
/// Nothing polls, and monitoring is switched off when the stream ends. The row warns that the screen can go dark
/// while something is close and monitoring is on. The header does not say that, and no Apple page was read for it, so
/// it is not confirmed. Check it on a device before keeping the sentence.
///
/// Battery: monitoring is on only while the stream is, and no header gives its cost, so what it takes is not confirmed.
/// Nothing here reacts to Low Power Mode.
///
/// Permission: none.
struct ProximitySource: SensorSource {
    #if os(iOS)
    func access() -> SensorAccess { .allowed }
    func requestAccess() async -> SensorAccess { .allowed }

    func events() -> AsyncStream<SensorEvent<ProximityValue>> {
        AsyncStream { continuation in
            let device = UIDevice.current
            device.isProximityMonitoringEnabled = true
            continuation.yield(.reading(Reading(ProximityValue(isClose: device.proximityState))))
            let task = Task {
                for await _ in NotificationCenter.default.notifications(named: UIDevice.proximityStateDidChangeNotification) {
                    continuation.yield(.reading(Reading(ProximityValue(isClose: UIDevice.current.proximityState))))
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
                Task { @MainActor in UIDevice.current.isProximityMonitoringEnabled = false }
            }
        }
    }
    #else
    func access() -> SensorAccess { .notAvailable }
    func requestAccess() async -> SensorAccess { .notAvailable }
    func events() -> AsyncStream<SensorEvent<ProximityValue>> { AsyncStream { $0.finish() } }
    #endif

    func describe(_ value: ProximityValue, in locale: Locale) -> SensorText {
        SensorText(words: value.isClose ? String(localized: "Something is close") : String(localized: "Nothing is close"))
    }
}
