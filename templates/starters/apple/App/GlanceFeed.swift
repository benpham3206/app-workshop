#if MODULE_WIDGETS
import Observation
import SwiftUI
import WidgetKit

/// Keeps the widgets' snapshot in step with the results, and tells the widgets to reload only when it changed.
///
/// A widget gets a fixed budget of reloads from the system, so this writes the snapshot when the results, the pins, or the
/// words choice change, compares it with what the file already holds, and reloads the widgets only if the two differ. A
/// launch that finds nothing changed writes nothing and reloads nothing.
@MainActor
final class GlanceFeed {
    static let shared = GlanceFeed()

    private weak var task: FirstTask?
    #if MODULE_PINS
    private weak var pins: PinShelf?
    #endif
    private var last: GlanceSnapshot?

    /// Whether the person lets widgets show a result's words. On until they say otherwise, since the system hides the words
    /// of a private text on a locked device, and a person who wants none turns this off.
    static var showsWords: Bool {
        UserDefaults.standard.object(forKey: Store.Key.glanceWords) as? Bool ?? true
    }

    #if MODULE_PINS
    func follow(_ task: FirstTask, pins: PinShelf) {
        // Each window calls this as it opens, and one watcher is enough.
        guard self.task !== task else { return }
        self.task = task
        self.pins = pins
        start()
    }
    #else
    func follow(_ task: FirstTask) {
        guard self.task !== task else { return }
        self.task = task
        start()
    }
    #endif

    private func start() {
        refresh()
        watch()
    }

    /// Looks at the results, and again after each change. `withObservationTracking` fires once, before the change lands, so
    /// the read happens on the next turn and then starts watching again.
    private func watch() {
        guard let task else { return }
        withObservationTracking {
            _ = task.entries
            _ = task.stored
            #if MODULE_PINS
            _ = pins?.pinned
            #endif
        } onChange: {
            Task { @MainActor in
                self.refresh()
                self.watch()
            }
        }
    }

    /// Writes the snapshot when it differs from the one the widgets hold, and reloads them.
    func refresh() {
        // Results this build has not read, such as before the first unlock, are not an empty list: leave the file as it is.
        guard let task, task.stored == .readable else { return }
        #if MODULE_PINS
        let pinned = pins?.pinned ?? [:]
        #else
        let pinned: [Entry.ID: Date] = [:]
        #endif
        let snapshot = GlanceSnapshot.make(
            from: task.entries, pinned: pinned, attachments: attachments(of: task.entries), showsWords: Self.showsWords)
        let held = last ?? GlanceFile.read()
        // No results is no file, so Erase Everything leaves nothing of the person's in the shared folder.
        if task.entries.isEmpty {
            guard held != nil else { return }
            last = nil
            GlanceFile.erase()
        } else {
            guard snapshot != held else { return }
            last = snapshot
            GlanceFile.write(snapshot)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: GlanceFile.kind)
    }

    /// Removes the file and forgets what was written, for Erase Everything.
    func erase() -> Bool {
        last = nil
        let erased = GlanceFile.erase()
        WidgetCenter.shared.reloadTimelines(ofKind: GlanceFile.kind)
        return erased
    }

    private func attachments(of entries: [Entry]) -> [Entry.ID: Int] {
        #if MODULE_ATTACHMENTS
        // Read when the snapshot is made, so a thing added to a result shows in a widget with the next change.
        Dictionary(grouping: AttachmentShelf.all(in: .standard), by: \.entry).mapValues(\.count)
        #else
        [:]
        #endif
    }
}

/// The one switch for widgets, in Settings: whether a result's words show on them at all.
struct GlanceSection: View {
    @AppStorage(Store.Key.glanceWords) private var showsWords = true

    var body: some View {
        Section {
            Toggle("Show Words in Widgets", isOn: $showsWords)
        } header: {
            Text("Widgets")
        } footer: {
            Text(
                "Widgets show the title of a result on the Home Screen and the Lock Screen. A locked device hides it. Turn this off to show only that a result exists."
            )
        }
        .onChange(of: showsWords) {
            GlanceFeed.shared.refresh()
        }
    }
}
#endif
