import Foundation

#if os(iOS) || os(watchOS)
import CoreMotion
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let motionPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let motion = Sensor(
        id: "motion",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: motionPurpose,
        note: "Tilt is measured from lying flat. The heading is from the compass, which can be off near metal.",
        live: SensorLive(makeReader: { SensorReader(MotionSource()) })
    ) {
        #if os(iOS) || os(watchOS)
        MotionSource.manager.isDeviceMotionAvailable
        #else
        false
        #endif
    }
}

/// One reading of the device's motion, in the units Core Motion uses.
struct MotionValue: Equatable, Sendable {
    /// Which way down is, in g, on the device's own axes. Lying face up reads (0, 0, -1).
    var gravityX: Double
    var gravityY: Double
    var gravityZ: Double
    /// How hard the person is moving the device, in g, with gravity taken out.
    var acceleration: Double
    /// How fast the device is turning, in radians a second.
    var rotation: Double
    /// Degrees clockwise from magnetic north, 0 up to 360. Nil when the compass is not ready or not there.
    var heading: Double?
}

/// Device motion from Core Motion: the accelerometer and gyroscope fused by the system, and the magnetometer for
/// the heading when the device has one.
///
/// Rate: five readings a second. Text that changes faster than that cannot be read, so a faster rate would cost
/// battery and heat for nothing a person could see. The header says to check the true update interval, because the
/// hardware may not match the one asked for (CMMotionManager.h, read 2026-12-15).
///
/// Battery: the fused feed and, with a heading, the magnetometer run for as long as the stream does, and no header
/// gives a cost for either, so what five readings a second costs is not confirmed. The stream ends when the row leaves
/// the screen or the app leaves the foreground, and nothing here reacts to Low Power Mode.
///
/// Permission: the iOS 27.2 SDK adds `CMMotionManager.authorizationStatus` (CMMotionManager.h, read 2026-12-15), so this
/// reads it where it exists. Before 27.2 raw motion asked for nothing. Whether starting it now shows a prompt is not
/// confirmed, so the app carries the Motion & Fitness reason either way: a prompt without a reason closes the app.
struct MotionSource: SensorSource {
    static let interval: TimeInterval = 0.2

    #if os(iOS) || os(watchOS)
    // Apple asks for one motion manager in an app, because several lower each other's data rate.
    static let manager = CMMotionManager()

    func access() -> SensorAccess {
        guard Self.manager.isDeviceMotionAvailable else { return .notAvailable }
        if #available(iOS 27.2, watchOS 27.2, *) {
            return motionAccess(CMMotionManager.authorizationStatus)
        }
        return .allowed
    }

    // Starting the updates is what asks, if the system asks at all, so there is nothing to show first.
    func requestAccess() async -> SensorAccess {
        let now = access()
        return now == .notAsked ? .allowed : now
    }

    func events() -> AsyncStream<SensorEvent<MotionValue>> {
        AsyncStream { continuation in
            // Core Motion is thread safe. The reference is only used to stop it from `onTermination`.
            nonisolated(unsafe) let manager = Self.manager
            manager.deviceMotionUpdateInterval = Self.interval
            let handler: CMDeviceMotionHandler = { motion, error in
                if let motion {
                    continuation.yield(.reading(Reading(MotionValue(motion))))
                } else if let error = error as NSError?, error.domain == CMErrorDomain,
                    error.code == Int(CMErrorMotionActivityNotAuthorized.rawValue)
                {
                    continuation.yield(.access(.denied))
                }
            }
            // Delivered on the main queue, which is the actor this code runs on.
            if CMMotionManager.availableAttitudeReferenceFrames().contains(.xMagneticNorthZVertical) {
                manager.startDeviceMotionUpdates(using: .xMagneticNorthZVertical, to: .main, withHandler: handler)
            } else {
                manager.startDeviceMotionUpdates(to: .main, withHandler: handler)
            }
            continuation.onTermination = { _ in manager.stopDeviceMotionUpdates() }
        }
    }
    #else
    func access() -> SensorAccess { .notAvailable }
    func requestAccess() async -> SensorAccess { .notAvailable }
    func events() -> AsyncStream<SensorEvent<MotionValue>> { AsyncStream { $0.finish() } }
    #endif

    func describe(_ value: MotionValue, in locale: Locale) -> SensorText {
        let words: String
        if value.gravityZ <= -0.9 {
            words = String(localized: "Lying face up")
        } else if value.gravityZ >= 0.9 {
            words = String(localized: "Lying face down")
        } else if value.gravityY <= -0.9 {
            words = String(localized: "Upright")
        } else if value.gravityY >= 0.9 {
            words = String(localized: "Upside down")
        } else if abs(value.gravityX) >= 0.9 {
            words = String(localized: "On its side")
        } else {
            words = String(localized: "Tilted")
        }
        let tilt = acos(min(1, abs(value.gravityZ))) * 180 / .pi
        var numbers = [String(localized: "Tilt \(SensorFormat.angle(tilt, in: locale))")]
        if let heading = value.heading {
            numbers.append(String(localized: "Heading \(Self.compass(heading)), \(SensorFormat.angle(heading, in: locale))"))
        }
        return SensorText(words: words, numbers: numbers.formatted(.list(type: .and, width: .narrow)))
    }

    /// The point of the compass for a heading, eight to the circle.
    static func compass(_ degrees: Double) -> String {
        switch Int((degrees / 45).rounded()) % 8 {
        case 0: String(localized: "north")
        case 1: String(localized: "northeast")
        case 2: String(localized: "east")
        case 3: String(localized: "southeast")
        case 4: String(localized: "south")
        case 5: String(localized: "southwest")
        case 6: String(localized: "west")
        default: String(localized: "northwest")
        }
    }
}

#if os(iOS) || os(watchOS)
extension MotionValue {
    fileprivate init(_ motion: CMDeviceMotion) {
        let user = motion.userAcceleration
        let rotation = motion.rotationRate
        self.init(
            gravityX: motion.gravity.x, gravityY: motion.gravity.y, gravityZ: motion.gravity.z,
            acceleration: (user.x * user.x + user.y * user.y + user.z * user.z).squareRoot(),
            rotation: (rotation.x * rotation.x + rotation.y * rotation.y + rotation.z * rotation.z).squareRoot(),
            heading: motion.heading >= 0 ? motion.heading : nil)
    }
}

private func motionAccess(_ status: CMAuthorizationStatus) -> SensorAccess {
    switch status {
    case .notDetermined: .notAsked
    case .restricted: .restricted
    case .denied: .denied
    case .authorized: .allowed
    @unknown default: .notAsked
    }
}
#endif
