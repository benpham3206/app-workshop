import Foundation
import Observation
import SwiftUI

#if os(macOS) && canImport(Multitouch)
import Multitouch
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let trackpadPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let trackpad = Sensor(
        id: "trackpad",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: trackpadPurpose,
        note: "Reads Apple's private MultitouchSupport framework. App Review rejects apps that do, so ship outside the App Store with Developer ID.",
        live: SensorLive(
            makeReader: { SensorReader(TrackpadSource()) },
            accessory: { reader in AnyView(TrackpadProbe(reader: reader)) })
    ) {
        #if os(macOS) && canImport(Multitouch)
        true
        #else
        false
        #endif
    }
}

/// One finger contact on a Mac trackpad, with normalized coordinates.
nonisolated struct TrackpadContact: Equatable, Identifiable, Sendable {
    let id: Int32
    /// Normalized left-to-right position on the trackpad (0 to 1).
    let x: Double
    /// Normalized bottom-to-top position on the trackpad (0 to 1).
    let y: Double
    /// Contact size reported by MultitouchSupport.
    let size: Double
    let isTouching: Bool
}

/// All contacts reported in one trackpad frame, with the surface width-to-height ratio.
nonisolated struct TrackpadValue: Equatable, Sendable {
    var contacts: [TrackpadContact]
    var aspectRatio: Double

    static let empty = TrackpadValue(contacts: [], aspectRatio: 1.6)
}

/// Reads Mac trackpad contacts through Apple's private `MultitouchSupport` framework.
///
/// The private framework is loaded only after the person turns the sensor on, never at launch.
/// If the framework is missing, cannot be opened, or reports no multitouch devices, `access()`
/// returns `.notAvailable` without crashing.
///
/// Rate: delivered by the system callback while the stream is open. Turning the switch off or
/// leaving the view cancels the stream, which calls `stop()` on the listener.
///
/// Permission: none. App Review rejects apps that load `MultitouchSupport`, so this sensor is
/// for apps distributed outside the App Store.
struct TrackpadSource: SensorSource {
    func access() -> SensorAccess {
        #if os(macOS) && canImport(Multitouch)
        guard let listener = MultitouchListener.shared, !listener.devices.isEmpty else {
            return .notAvailable
        }
        return .allowed
        #else
        .notAvailable
        #endif
    }

    func requestAccess() async -> SensorAccess { access() }

    func events() -> AsyncStream<SensorEvent<TrackpadValue>> {
        #if os(macOS) && canImport(Multitouch)
        return AsyncStream { continuation in
            guard let listener = MultitouchListener.shared, !listener.devices.isEmpty else {
                continuation.yield(.access(.notAvailable))
                continuation.finish()
                return
            }
            let ratios = Dictionary(
                uniqueKeysWithValues: listener.devices.map { device in
                    let height = Double(device.surfaceSize.y)
                    let ratio = height > 0 ? Double(device.surfaceSize.x) / height : 1.6
                    return (device.id, max(1.0, min(2.4, ratio)))
                })
            let defaultRatio = listener.devices.first.map { ratios[$0.id] ?? 1.6 } ?? 1.6
            Task { @MainActor in
                TrackpadRelay.shared.reset(aspectRatio: defaultRatio)
            }
            listener.start { frame in
                let contacts = frame.contacts.map { contact in
                    TrackpadContact(
                        id: contact.identifier,
                        x: Double(contact.position.x),
                        y: Double(contact.position.y),
                        size: Double(contact.size),
                        isTouching: contact.phase.isTouching
                    )
                }
                let value = TrackpadValue(contacts: contacts, aspectRatio: ratios[frame.deviceID] ?? defaultRatio)
                continuation.yield(.reading(Reading(value)))
                Task { @MainActor in
                    TrackpadRelay.shared.update(value)
                }
            }
            continuation.onTermination = { _ in
                listener.stop()
                Task { @MainActor in
                    TrackpadRelay.shared.reset(aspectRatio: defaultRatio)
                }
            }
        }
        #else
        AsyncStream { $0.finish() }
        #endif
    }

    func describe(_ value: TrackpadValue, in locale: Locale) -> SensorText {
        SensorText(words: Self.fingerCount(value.contacts.count, in: locale))
    }

    static func fingerCount(_ count: Int, in locale: Locale = .autoupdatingCurrent) -> String {
        switch count {
        case 0: String(localized: "No fingers")
        case 1: String(localized: "1 finger")
        default: String(localized: "\(SensorFormat.count(count, in: locale)) fingers")
        }
    }
}

/// Holds the latest trackpad frame so the probe canvas redraws without storing raw history.
@Observable
final class TrackpadRelay {
    static let shared = TrackpadRelay()

    private(set) var value = TrackpadValue.empty

    func update(_ value: TrackpadValue) {
        self.value = value
    }

    func reset(aspectRatio: Double = 1.6) {
        value = TrackpadValue(contacts: [], aspectRatio: aspectRatio)
    }
}

/// Draws each finger on a trackpad-shaped surface using SwiftUI Canvas.
private struct TrackpadProbe: View {
    let reader: SensorReader
    private let relay = TrackpadRelay.shared

    var body: some View {
        switch reader.state {
        case .notAvailable:
            Text("Cannot read the trackpad here.")
                .themeFont(.footnote)
                .foregroundStyle(.secondary)
        case .waiting, .reading:
            let count = relay.value.contacts.count
            VStack(alignment: .leading, spacing: Theme.gap(2)) {
                Canvas { context, size in
                    for contact in relay.value.contacts {
                        let center = CGPoint(
                            x: contact.x * size.width,
                            y: (1.0 - contact.y) * size.height
                        )
                        let radius = max(8, min(size.width * 0.14, max(0.2, contact.size) * size.width * 0.045))
                        let rect = CGRect(
                            x: center.x - radius,
                            y: center.y - radius,
                            width: radius * 2,
                            height: radius * 2
                        )
                        // A finger that hovers is drawn faint, in the product's accent like one that touches.
                        var finger = context
                        finger.opacity = contact.isTouching ? 1 : 0.35
                        finger.fill(Path(ellipseIn: rect), with: .style(ThemeColor.accent))
                    }
                }
                .aspectRatio(relay.value.aspectRatio, contentMode: .fit)
                .frame(maxWidth: 320)
                .background(.quaternary.opacity(0.35), in: Theme.shape)
                .overlay(Theme.shape.strokeBorder(.separator, lineWidth: 1))
                .clipShape(Theme.shape)
                .accessibilityHidden(true)

                Text(TrackpadSource.fingerCount(count))
                    .themeFont(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        case .off, .asking, .needsPermission, .denied, .restricted, .failed:
            EmptyView()
        }
    }
}
