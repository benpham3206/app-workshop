#if os(iOS)
import SwiftUI

/// Where a list rests and how far below that it stands: while a finger pulls it, while it waits under the refresh
/// spinner, and on its way back. What is drawn over the list, such as the message of an empty one, stays with it by these.
@Observable
final class ListPull {
    /// The distance from the top of the screen to the list at rest, without the room for the spinner.
    private(set) var rest = 0.0
    private(set) var shift = 0.0
    @ObservationIgnored private var inset = 0.0
    @ObservationIgnored private var spinner = 0.0
    #if DEBUG
    @ObservationIgnored private(set) var motionOffset: Double?
    @ObservationIgnored private(set) var motionInset: Double?
    #endif

    /// The list makes room for its spinner by adding 60 points to its top inset in one step, with the finger still down,
    /// and takes them back in one step at the end (measured on iOS 27.0, 2026-12-16). The safe area does the same. So a
    /// step while the list is pulled is the spinner. The title that shrinks on a scroll moves the inset a little at a
    /// time, and a turn of the phone moves it while the list is at rest.
    fileprivate func moved(to offset: Double, inset new: Double) {
        #if DEBUG
        if MotionWatchSwitch.enabled {
            motionOffset = offset
            motionInset = new
        }
        #endif
        let step = new - inset
        if step > 20, shift > 20 { spinner = step }
        if step < -20 { spinner = 0 }
        inset = new
        rest = new - spinner
        shift = -offset - rest
    }

    /// Runs a refresh and keeps the spinner turning for as long as a finger holds the list below it. The list settles
    /// to the spinner's height when the finger lets go, which is how the end of the hold is known.
    func refresh(_ work: () async -> Void) async {
        await work()
        while spinner > 0, shift > spinner + 1, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}

/// A view of its own, so that a pull draws only this again and not the screen around it.
private struct MovesWithList: ViewModifier {
    let pull: ListPull

    func body(content: Content) -> some View {
        content
            .padding(.top, pull.rest)
            .offset(y: pull.shift)
            .ignoresSafeArea(.container, edges: pull.rest > 0 ? .top : [])
    }
}

extension View {
    func moves(with pull: ListPull) -> some View {
        modifier(MovesWithList(pull: pull))
    }

    /// Reports this list's place to `pull` on every frame. A `List` on iOS 27.0 reports no scroll phase to follow.
    func reportsPull(to pull: ListPull) -> some View {
        onScrollGeometryChange(for: [Double].self) {
            [$0.contentOffset.y, $0.contentInsets.top]
        } action: { _, now in
            pull.moved(to: now[0], inset: now[1])
        }
    }
}
#endif
