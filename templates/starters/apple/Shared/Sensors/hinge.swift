import Foundation
import Observation
import SwiftUI

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let hingePurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let hinge = Sensor(
        id: "hinge",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: hingePurpose,
        note: "A phone that does not fold has no hinge to read. The angle is for a readout. Lay the screen out with the system's own layout, not with this.",
        live: SensorLive(
            makeReader: { SensorReader(HingeSource()) },
            accessory: { _ in AnyView(HingeProbe()) })
    ) {
        // No call says whether a device folds. An iPhone that does not fold never sends a hinge
        // change, so its switch turns on and nothing arrives.
        #if os(iOS)
        if #available(iOS 27.1, *) { true } else { false }
        #else
        false
        #endif
    }
}

enum HingeStatus: Equatable, Sendable {
    case closed, partiallyOpen, fullyOpen
    /// The view has left the screen that has a hinge, or this one has none.
    case noHinge
}

struct HingeValue: Equatable, Sendable {
    var status: HingeStatus
    /// Degrees. Nil when there is no hinge to measure.
    var degrees: Double?
}

/// The fold of an iPhone Duo, from SwiftUI's `onHingeChange`.
///
/// What the SDK offers: a status (closed, partially open, fully open) and the angle, in `DeviceHinge`, delivered to
/// `View.onHingeChange(isEnabled:_:)` (SwiftUICore.swiftinterface, iOS 27.3 SDK, `anyAppleOS 27.1`, read 2026-12-15).
/// UIKit has the same two values in `UIHinge`, delivered by `UIHingeInteraction` (UIHinge.h, UIHingeInteraction.h,
/// read 2026-12-15). So there is an angle and not only a layout signal.
///
/// Rate: the system's. UIHinge.h says updates arrive while the hinge is moving, at a pace the system sets, and that the
/// granularity of the angle can change, so this asks for nothing faster and a person sees what the system sends. Its
/// header also says not to use hinge updates for layout. Use `UIArrangementViewController` or `UIView.ReservedRegion`
/// for that. This reader is for a readout or for an app that treats the hinge as input.
///
/// A hinge arrives through a view, and a stream does not, so `HingeRelay` joins them: the probe view under the row
/// passes each change to the relay, and the relay feeds the stream. The probe listens only while a stream is open, so
/// turning the switch off turns the modifier off.
///
/// Not confirmed: that the handler runs once with the current state when `isEnabled` turns true, which UIKit's
/// interaction does. Without that, the row waits until the hinge moves. Also not confirmed: what a phone that does not
/// fold sends. No folding phone, and no simulator of one, was used for this.
///
/// Battery: the listener is on only while the stream is, and no header or interface gives a cost for it, so what it takes
/// is not confirmed. Nothing here reacts to Low Power Mode.
///
/// Permission: none.
struct HingeSource: SensorSource {
    func access() -> SensorAccess {
        #if os(iOS)
        if #available(iOS 27.1, *) { .allowed } else { .notAvailable }
        #else
        .notAvailable
        #endif
    }

    func requestAccess() async -> SensorAccess { access() }

    func events() -> AsyncStream<SensorEvent<HingeValue>> {
        HingeRelay.shared.open()
    }

    func describe(_ value: HingeValue, in locale: Locale) -> SensorText {
        let words: String
        switch value.status {
        case .closed: words = String(localized: "Closed")
        case .partiallyOpen: words = String(localized: "Part open")
        case .fullyOpen: words = String(localized: "Open")
        case .noHinge: words = String(localized: "No hinge here")
        }
        return SensorText(words: words, numbers: value.degrees.map { SensorFormat.angle($0, in: locale) } ?? "")
    }
}

/// Carries hinge changes from the view that sees them to the stream that reads them.
@Observable
final class HingeRelay {
    static let shared = HingeRelay()

    /// True while a stream is open. The probe turns the modifier on only then.
    private(set) var isListening = false
    @ObservationIgnored private var continuation: AsyncStream<SensorEvent<HingeValue>>.Continuation?

    func open() -> AsyncStream<SensorEvent<HingeValue>> {
        AsyncStream { continuation in
            self.continuation = continuation
            isListening = true
            continuation.onTermination = { _ in
                Task { @MainActor in
                    HingeRelay.shared.continuation = nil
                    HingeRelay.shared.isListening = false
                }
            }
        }
    }

    func receive(_ value: HingeValue) {
        continuation?.yield(.reading(Reading(value)))
    }
}

/// An empty view that listens for the hinge while the relay has a stream open.
private struct HingeProbe: View {
    private let relay = HingeRelay.shared

    var body: some View {
        #if os(iOS)
        if #available(iOS 27.1, *) {
            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .onHingeChange(isEnabled: relay.isListening) { _, new in
                    relay.receive(HingeValue(new.hinge))
                }
        }
        #endif
    }
}

#if os(iOS)
@available(iOS 27.1, *)
extension HingeValue {
    fileprivate init(_ hinge: DeviceHinge?) {
        guard let hinge else {
            self.init(status: .noHinge, degrees: nil)
            return
        }
        let status: HingeStatus =
            hinge.status == .closed ? .closed : hinge.status == .partiallyOpen ? .partiallyOpen : .fullyOpen
        self.init(status: status, degrees: hinge.angle.degrees)
    }
}
#endif
