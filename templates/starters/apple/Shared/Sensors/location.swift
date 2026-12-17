import Foundation
import SwiftUI

#if os(iOS) || os(watchOS)
import CoreLocation
#endif

#if os(iOS)
import CoreLocationUI
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let locationPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let location = Sensor(
        id: "location",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: locationPurpose,
        note: "Only while the app is open. A location that says approximate is a wider area, because the person chose that in Settings.",
        live: SensorLive(
            makeReader: { SensorReader(LocationSource()) },
            accessory: { reader in
                #if os(iOS)
                AnyView(LocationShareButton(reader: reader))
                #else
                AnyView(EmptyView())
                #endif
            })
    ) {
        // A Mac app asks through a different key and a sandbox entitlement that this starter does not write, so the
        // Mac says no. Location Services being off is the permission path's job, not this one's.
        #if os(iOS) || os(watchOS)
        true
        #else
        false
        #endif
    }
}

/// Where the device is, with how sure it is.
struct LocationValue: Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    /// Meters. The true position is inside a circle of this radius around the reading.
    var accuracy: Double
    /// Meters a second. Nil when the device does not know.
    var speed: Double?
    /// True when the person gave the app an approximate location, which is a wide area and not a point.
    var isApproximate: Bool
}

/// The device's position from Core Location, while the app is in use.
///
/// Rate: `CLLocationUpdate.liveUpdates(.default)`, the configuration for an app that has no navigation or workout to
/// follow. The system chooses how often and sends nothing while the device is still. Fitness and navigation
/// configurations keep the radios busier and are for a person who is on a run or a drive (CoreLocation.swiftinterface,
/// iOS 27.3 SDK, read 2026-12-15). The call has no interval and no distance filter to set.
///
/// Battery and heat: this is the reader that costs the most, because a fix keeps the radios busy. CLLocationManager.h
/// says to ask for no more accuracy than the use needs (`desiredAccuracy`, read 2026-12-15), and the `.default`
/// configuration is the least eager one here. The stream ends when the row leaves the screen or the app leaves the
/// foreground. Nothing here reacts to Low Power Mode, and whether Core Location lowers its own rate under it is not
/// confirmed.
///
/// Permission: While Using, and nothing else. The app never asks for Always and never sets a background session, so
/// the updates stop when the app leaves the foreground. A `CLServiceSession` is held while the stream runs, which is
/// how an app tells Core Location that it is using location now (CLServiceSession.h, read 2026-12-15).
struct LocationSource: SensorSource {
    #if os(iOS) || os(watchOS)
    func access() -> SensorAccess {
        Self.access(CLLocationManager().authorizationStatus)
    }

    static func access(_ status: CLAuthorizationStatus) -> SensorAccess {
        switch status {
        case .notDetermined: .notAsked
        case .restricted: .restricted
        case .denied: .denied
        case .authorizedAlways, .authorizedWhenInUse: .allowed
        @unknown default: .notAsked
        }
    }

    /// Shows the While Using prompt, which has Allow Once in it. The answer comes through the manager's delegate.
    func requestAccess() async -> SensorAccess {
        await withCheckedContinuation { continuation in
            LocationAsker().ask(continuation)
        }
    }

    func events() -> AsyncStream<SensorEvent<LocationValue>> {
        AsyncStream { continuation in
            let task = Task {
                let session = CLServiceSession(authorization: .whenInUse)
                defer { session.invalidate() }
                do {
                    for try await update in CLLocationUpdate.liveUpdates(.default) {
                        if update.authorizationDenied {
                            continuation.yield(.access(.denied))
                        } else if update.authorizationRestricted {
                            continuation.yield(.access(.restricted))
                        } else if let location = update.location {
                            continuation.yield(.reading(Reading(LocationValue(location, isApproximate: update.accuracyLimited))))
                        }
                    }
                } catch {
                    // The updates ended with an error, which finishes the stream, and the row says it stopped.
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    #else
    func access() -> SensorAccess { .notAvailable }
    func requestAccess() async -> SensorAccess { .notAvailable }
    func events() -> AsyncStream<SensorEvent<LocationValue>> { AsyncStream { $0.finish() } }
    #endif

    func describe(_ value: LocationValue, in locale: Locale) -> SensorText {
        let words =
            value.isApproximate ? String(localized: "Approximate location") : String(localized: "Location found")
        let latitude = SensorFormat.coordinate(value.latitude, isApproximate: value.isApproximate, in: locale)
        let longitude = SensorFormat.coordinate(value.longitude, isApproximate: value.isApproximate, in: locale)
        let north = value.latitude >= 0 ? String(localized: "\(latitude) N") : String(localized: "\(latitude) S")
        let east = value.longitude >= 0 ? String(localized: "\(longitude) E") : String(localized: "\(longitude) W")
        var numbers = [
            [north, east].formatted(.list(type: .and, width: .narrow)),
            String(localized: "Accurate to about \(SensorFormat.length(value.accuracy, in: locale))"),
        ]
        // Under half a meter a second is the device drifting, not moving.
        if let speed = value.speed, speed >= 0.5 {
            numbers.append(String(localized: "Moving at \(SensorFormat.speed(speed, in: locale))"))
        }
        return SensorText(words: words, numbers: numbers.formatted(.list(type: .and, width: .narrow)))
    }
}

#if os(iOS) || os(watchOS)
extension LocationValue {
    fileprivate init(_ location: CLLocation, isApproximate: Bool) {
        self.init(
            latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
            accuracy: max(0, location.horizontalAccuracy),
            speed: location.speed >= 0 ? location.speed : nil,
            isApproximate: isApproximate)
    }
}

/// Asks for While Using and waits for the answer. It keeps itself alive until the system answers, because the
/// manager's delegate is weak.
private final class LocationAsker: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<SensorAccess, Never>?
    private var keepAlive: LocationAsker?

    func ask(_ continuation: CheckedContinuation<SensorAccess, Never>) {
        self.continuation = continuation
        keepAlive = self
        manager.delegate = self
        manager.requestWhenInUseAuthorization()
    }

    // The manager also calls this once as soon as the delegate is set, with the status it already has.
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager.authorizationStatus != .notDetermined, let continuation else { return }
        self.continuation = nil
        keepAlive = nil
        continuation.resume(returning: LocationSource.access(manager.authorizationStatus))
    }
}
#endif

#if os(iOS)
/// The system's location button, shown after a no. One tap gives the app this session's location without a change in
/// Settings, like Allow Once (CLLocationButton.h, read 2026-12-15). The header does not say whether it works after a
/// no, which is not confirmed, so the row keeps its Open Settings button beside it.
private struct LocationShareButton: View {
    let reader: SensorReader

    var body: some View {
        if reader.state == .denied {
            LocationButton(.currentLocation) { reader.retry() }
                .labelStyle(.titleAndIcon)
        }
    }
}
#endif
