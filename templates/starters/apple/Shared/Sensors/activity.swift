import Foundation
import os

#if os(iOS) || os(watchOS)
// Core Motion's reading classes are not marked Sendable. The handlers below copy what they need out of them at once.
@preconcurrency import CoreMotion
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let activityPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let activity = Sensor(
        id: "activity",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: activityPurpose,
        note: "Steps and distance are counted from the start of today. The kind of movement is the system's best guess.",
        live: SensorLive(makeReader: { SensorReader(ActivitySource()) })
    ) {
        #if os(iOS) || os(watchOS)
        CMMotionActivityManager.isActivityAvailable() || CMPedometer.isStepCountingAvailable()
        #else
        false
        #endif
    }
}

/// What the person is doing, as the system classifies it.
nonisolated enum ActivityKind: Equatable, Sendable {
    case unknown, stationary, walking, running, cycling, vehicle
}

nonisolated struct ActivityValue: Equatable, Sendable {
    var kind: ActivityKind
    /// Steps since the start of today. Nil when this device cannot count them.
    var steps: Int?
    /// Meters walked or run since the start of today. Nil when this device cannot measure it.
    var meters: Double?
}

/// The kind of movement from Core Motion's activity manager, and today's steps and distance from its pedometer.
///
/// Rate: both calls send a reading when something changes and have no interval to set (CMPedometer.h and
/// CMMotionActivityManager.h, read 2026-12-15). The system decides how often.
///
/// Battery: both feeds run while the stream does and stop with it. No header gives a cost for either, so what they take
/// is not confirmed. Nothing here reacts to Low Power Mode.
///
/// Permission: Motion & Fitness. The prompt appears when the updates start. A no comes as an error from the
/// pedometer, and the activity manager sends nothing, so a silent activity feed checks the status again.
struct ActivitySource: SensorSource {
    #if os(iOS) || os(watchOS)
    func access() -> SensorAccess {
        guard CMMotionActivityManager.isActivityAvailable() || CMPedometer.isStepCountingAvailable() else { return .notAvailable }
        switch CMMotionActivityManager.authorizationStatus() {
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

    func events() -> AsyncStream<SensorEvent<ActivityValue>> {
        AsyncStream { continuation in
            nonisolated(unsafe) let activities = CMMotionActivityManager()
            nonisolated(unsafe) let pedometer = CMPedometer()
            // Both feeds fill one value from the queues they call back on, so a lock holds it.
            let latest = OSAllocatedUnfairLock(initialState: ActivityValue(kind: .unknown, steps: nil, meters: nil))
            let send: @Sendable (ActivityValue) -> Void = { continuation.yield(.reading(Reading($0))) }
            if CMMotionActivityManager.isActivityAvailable() {
                let onActivity: @Sendable (CMMotionActivity?) -> Void = { activity in
                    guard let activity else {
                        if CMMotionActivityManager.authorizationStatus() == .denied { continuation.yield(.access(.denied)) }
                        return
                    }
                    send(
                        latest.withLock { value in
                            value.kind = ActivityKind(activity)
                            return value
                        })
                }
                activities.startActivityUpdates(to: OperationQueue(), withHandler: onActivity)
            }
            if CMPedometer.isStepCountingAvailable() {
                let onSteps: @Sendable (CMPedometerData?, (any Error)?) -> Void = { data, error in
                    if let data {
                        send(
                            latest.withLock { value in
                                value.steps = data.numberOfSteps.intValue
                                value.meters = data.distance?.doubleValue
                                return value
                            })
                    } else if let error = error as NSError?, error.domain == CMErrorDomain,
                        error.code == Int(CMErrorMotionActivityNotAuthorized.rawValue)
                    {
                        continuation.yield(.access(.denied))
                    }
                }
                pedometer.startUpdates(from: Calendar.current.startOfDay(for: .now), withHandler: onSteps)
            }
            continuation.onTermination = { _ in
                activities.stopActivityUpdates()
                pedometer.stopUpdates()
            }
        }
    }
    #else
    func access() -> SensorAccess { .notAvailable }
    func requestAccess() async -> SensorAccess { .notAvailable }
    func events() -> AsyncStream<SensorEvent<ActivityValue>> { AsyncStream { $0.finish() } }
    #endif

    func describe(_ value: ActivityValue, in locale: Locale) -> SensorText {
        let words: String
        switch value.kind {
        case .unknown: words = String(localized: "Counting")
        case .stationary: words = String(localized: "Still")
        case .walking: words = String(localized: "Walking")
        case .running: words = String(localized: "Running")
        case .cycling: words = String(localized: "Cycling")
        case .vehicle: words = String(localized: "In a vehicle")
        }
        var numbers: [String] = []
        if let steps = value.steps {
            numbers.append(String(localized: "\(steps) steps", locale: locale))
        }
        if let meters = value.meters {
            numbers.append(SensorFormat.length(meters, in: locale))
        }
        return SensorText(words: words, numbers: numbers.formatted(.list(type: .and, width: .narrow)))
    }
}

#if os(iOS) || os(watchOS)
extension ActivityKind {
    fileprivate nonisolated init(_ activity: CMMotionActivity) {
        if activity.automotive {
            self = .vehicle
        } else if activity.cycling {
            self = .cycling
        } else if activity.running {
            self = .running
        } else if activity.walking {
            self = .walking
        } else if activity.stationary {
            self = .stationary
        } else {
            self = .unknown
        }
    }
}
#endif
