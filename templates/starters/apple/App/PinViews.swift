#if MODULE_PINS
import SwiftUI

// How a person pins a result, and how a pinned result looks. `RootView.swift` applies these to its list and its detail.
// Every one needs a `PinShelf` in the environment and does nothing where there is none, so a window that has no shelf
// shows the list as it is without this module.

extension View {
    /// Makes a row of the results list pinnable. A swipe from the leading edge pins it or unpins it, and the row's
    /// context menu does the same, so the swipe is not the only way. A pinned row shows a pin that VoiceOver reads as
    /// "Pinned".
    ///
    /// With swipe actions of its own a row no longer gets the Delete that `onDelete` makes, so the trailing edge
    /// deletes through `delete`. `onDelete` still serves the Delete key and edit mode.
    func pinnable(_ entry: Entry, delete: @escaping () -> Void) -> some View {
        modifier(PinnableRow(entry: entry, delete: delete))
    }

    /// Adds a button to a result's detail that pins the result or unpins it.
    func pinButton(for entry: Entry) -> some View {
        modifier(PinButton(entry: entry))
    }

    /// Keeps the pins true to the results: a result that is removed takes its pin with it, Undo brings the pin back, and
    /// a relaunch forgets the pins of results that are gone.
    func pins(following task: FirstTask) -> some View {
        modifier(PinsFollowing(task: task))
    }

    /// Moves a row to its new place when it is pinned or unpinned. With Reduce Motion on, the row changes place without
    /// moving.
    func animatingPins() -> some View {
        modifier(PinsMoving())
    }
}

/// What a person does to a result, named for what it does now.
private struct PinAction: View {
    let isPinned: Bool

    var body: some View {
        if isPinned {
            Label("Unpin", systemImage: "pin.slash")
        } else {
            Label("Pin", systemImage: "pin")
        }
    }
}

/// Pins or unpins, and says so to VoiceOver, because the only sign for a person who cannot see the list is the row
/// that moved.
@MainActor
private func pinOrUnpin(_ pins: PinShelf, _ entry: Entry) {
    let isPinned = pins.toggle(entry.id)
    AccessibilityNotification.Announcement(String(localized: isPinned ? "Pinned" : "Unpinned")).post()
}

/// The pin on a pinned row. It is the app's accent. The system yellow on a white row reads about 1.5 to 1, and a symbol
/// that carries meaning needs 3 to 1. `Label` names it "Pinned" for VoiceOver.
private struct PinMark: View {
    var body: some View {
        Label("Pinned", systemImage: "pin.fill")
            .labelStyle(.iconOnly)
            .font(.subheadline)
            .foregroundStyle(Color.accentColor)
    }
}

private struct PinnableRow: ViewModifier {
    let entry: Entry
    let delete: () -> Void
    @Environment(PinShelf.self) private var pins: PinShelf?

    func body(content: Content) -> some View {
        if let pins {
            let isPinned = pins.isPinned(entry.id)
            HStack {
                content
                if isPinned {
                    Spacer(minLength: 8)
                    PinMark()
                }
            }
            // The title, the time, and "Pinned" are one row to VoiceOver, as the row's two lines were without the pin.
            .accessibilityElement(children: .combine)
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button {
                    pinOrUnpin(pins, entry)
                } label: {
                    PinAction(isPinned: isPinned).readableOnAccent()
                }
                .tint(Color.accentColor)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive, action: delete) {
                    Label("Delete", systemImage: "trash")
                }
            }
            .contextMenu {
                Button {
                    pinOrUnpin(pins, entry)
                } label: {
                    PinAction(isPinned: isPinned)
                }
            }
        } else {
            content
        }
    }
}

private struct PinButton: ViewModifier {
    let entry: Entry
    @Environment(PinShelf.self) private var pins: PinShelf?

    func body(content: Content) -> some View {
        content.toolbar {
            if let pins {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        pinOrUnpin(pins, entry)
                    } label: {
                        PinAction(isPinned: pins.isPinned(entry.id))
                    }
                }
            }
        }
    }
}

/// Reports what the task holds to the shelf. Every window has this, so each call must change nothing the second time.
private struct PinsFollowing: ViewModifier {
    let task: FirstTask
    @Environment(PinShelf.self) private var pins: PinShelf?

    func body(content: Content) -> some View {
        content
            .onChange(of: task.entries, initial: true) { pins?.follow(task) }
            .onChange(of: task.stored) { pins?.follow(task) }
            .onChange(of: task.restoration) { pins?.follow(task) }
    }
}

extension PinShelf {
    /// Brings the pins in line with what the task holds. The window calls it when the results, whether they can be read,
    /// or the last Undo change.
    ///
    /// A result that is gone loses its pin, unless the results cannot be read. An Undo moves the pin to the result it
    /// brought back. The task keeps its last Undo, so a call that repeats one finds nothing left to move.
    func follow(_ task: FirstTask) {
        follow(task.entries.map(\.id), readable: task.stored == .readable)
        if let restoration = task.restoration { restore(from: restoration.old, to: restoration.new) }
    }
}

private struct PinsMoving: ViewModifier {
    @Environment(PinShelf.self) private var pins: PinShelf?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : .default, value: pins?.pinned)
    }
}
#endif
