import Foundation

#if os(iOS) || os(watchOS)
import CoreMotion
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let altitudePurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let altitude = Sensor(
        id: "altitude",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: altitudePurpose,
        note: "The change in height since you turned it on. Weather also moves the air pressure, so a long reading drifts.",
        live: SensorLive(makeReader: { SensorReader(AltitudeSource()) })
    ) {
        #if os(iOS) || os(watchOS)
        CMAltimeter.isRelativeAltitudeAvailable()
        #else
        false
        #endif
    }
}

/// How far up or down the device has gone since the reading began, and the air pressure there.
struct AltitudeValue: Equatable, Sendable {
    /// Meters above the height where the reading began. Negative is below it.
    var meters: Double
    /// Air pressure in kilopascals.
    var kilopascals: Double
}

/// The barometer's relative altitude, from Core Motion.
///
/// Rate: the altimeter sends a reading when the height changes, and the call has no interval to set (CMAltimeter.h,
/// read 2026-12-15), so the system picks the rate.
///
/// Battery: the barometer runs while the stream does, and no header gives its cost, so how much it takes is not
/// confirmed. It stops with the stream. Nothing here reacts to Low Power Mode.
///
/// Permission: relative altitude is Motion & Fitness data. The prompt appears when the updates start, so
/// `requestAccess` has nothing to show first, and a no arrives as an error in the stream.
struct AltitudeSource: SensorSource {
    #if os(iOS) || os(watchOS)
    func access() -> SensorAccess {
        guard CMAltimeter.isRelativeAltitudeAvailable() else { return .notAvailable }
        switch CMAltimeter.authorizationStatus() {
        case .notDetermined: return .notAsked
        case .restricted: return .restricted
        case .denied: return .denied
        case .authorized: return .allowed
        @unknown default: return .notAsked
        }
    }

    func requestAccess() async -> SensorAccess {
        let now = access()
        return now == .notAsked ? .allowed : now
    }

    func events() -> AsyncStream<SensorEvent<AltitudeValue>> {
        AsyncStream { continuation in
            nonisolated(unsafe) let altimeter = CMAltimeter()
            altimeter.startRelativeAltitudeUpdates(to: .main) { data, error in
                if let data {
                    continuation.yield(
                        .reading(Reading(AltitudeValue(meters: data.relativeAltitude.doubleValue, kilopascals: data.pressure.doubleValue))))
                } else if let error = error as NSError?, error.domain == CMErrorDomain,
                    error.code == Int(CMErrorMotionActivityNotAuthorized.rawValue)
                {
                    continuation.yield(.access(.denied))
                }
            }
            // Calls to start are balanced by a call to stop, even after an error (CMAltimeter.h).
            continuation.onTermination = { _ in altimeter.stopRelativeAltitudeUpdates() }
        }
    }
    #else
    func access() -> SensorAccess { .notAvailable }
    func requestAccess() async -> SensorAccess { .notAvailable }
    func events() -> AsyncStream<SensorEvent<AltitudeValue>> { AsyncStream { $0.finish() } }
    #endif

    func describe(_ value: AltitudeValue, in locale: Locale) -> SensorText {
        // Half a meter is inside the barometer's noise, so it reads as level.
        let words =
            value.meters >= 0.5
            ? String(localized: "Higher") : value.meters <= -0.5 ? String(localized: "Lower") : String(localized: "Level")
        let change = SensorFormat.length(abs(value.meters), in: locale)
        let pressure = SensorFormat.pressure(value.kilopascals, in: locale)
        return SensorText(
            words: words,
            numbers: [change, pressure].formatted(.list(type: .and, width: .narrow)))
    }
}
