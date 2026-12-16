#if MODULE_HAPTICS
import SwiftUI

#if DEBUG

/// Every haptic of the module on one screen, each played by a tap, with its name and when to use it. It is a tool for the
/// builder, so a Release build leaves it out, and its words are not translated.
///
/// Play each one on an iPhone, because no simulator plays a haptic. A row that says it plays nothing here is one that
/// Apple's page gives to another platform, and the change a person sees has to be enough without it.
struct HapticsGallery: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: HapticGalleryNote.device)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                ForEach(HapticGalleryNote.groups, id: \.title) { group in
                    Section {
                        ForEach(group.haptics) { HapticRow(haptic: $0) }
                    } header: {
                        Text(verbatim: group.title)
                    }
                }
            }
            .navigationTitle(Text(verbatim: "Haptics Gallery"))
            #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                // The gallery changes nothing, so it has nothing to confirm. See the Close button in `AboutView.swift`.
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }
}

/// One system haptic: a button that plays it, with the line that says when to use it and where it plays.
private struct HapticRow: View {
    let haptic: Haptic
    @State private var plays = 0

    var body: some View {
        Button {
            plays += 1
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: haptic.title)
                    .font(.headline)
                Text(verbatim: haptic.use)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                Text(verbatim: HapticGalleryNote.platforms(of: haptic))
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .haptic(haptic, trigger: plays)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: "Plays this haptic"))
    }
}

/// The words of the gallery, and how it groups the moments.
enum HapticGalleryNote {
    static let groups: [(title: String, haptics: [Haptic])] = [
        ("The outcome of a task", [.succeeded, .warned, .failed]),
        ("A value moving through steps", [.picked, .switchedOn, .switchedOff, .reachedMinimum, .reachedMaximum]),
        ("A value crossing a threshold", [.rose, .fell]),
        ("An activity", [.started, .stopped]),
        ("A drag or a drawing", [.snapped, .levelChanged, .pathCompleted]),
        ("Two things meeting", [.bumped, .bumpedLight, .bumpedMedium, .bumpedHeavy, .bumpedRigid, .bumpedSolid, .bumpedSoft]),
        ("A control pressed and let go", [.pressedButton, .pressedIconButton, .pressedSlider, .pressedToggle, .pressedTab, .releasedSlider]),
    ]

    /// What this device does with the rows, by what it is. Sources: Apple's Core Haptics page, which lists iPad as a
    /// device that does not support haptics, and Apple's Playing haptics page, which says an Apple Pencil Pro and some
    /// trackpads can play haptics on certain iPad models (both read 2026-12-15).
    static var device: String {
        switch HapticDevice.current {
        case .phone:
            "This iPhone plays the rows that say iOS. A row for another platform plays nothing here."
        case .pad:
            "An iPad has no haptic motor, so nothing here is felt on the iPad itself. An Apple Pencil Pro and some trackpads can play haptics when connected to certain iPad models."
        case .mac:
            "A Mac plays the rows that say macOS on a Force Touch trackpad, while a finger is on it."
        }
    }

    static func platforms(of haptic: Haptic) -> String {
        let order: [(Haptic.Platform, String)] = [(.iOS, "iOS"), (.macOS, "macOS"), (.watchOS, "watchOS"), (.visionOS, "visionOS")]
        let names = order.filter { haptic.plays.contains($0.0) }.map(\.1).formatted(.list(type: .and))
        return haptic.playsHere ? "Plays on \(names)." : "Plays on \(names) only. Nothing plays here."
    }
}
#endif
#endif
