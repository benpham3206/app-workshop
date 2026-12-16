#if MODULE_WIDGETS
import Foundation
import os
#if os(macOS)
import Security
#endif

/// A short copy of the newest results, which the app writes when the results change and every widget reads.
///
/// A widget must never read the app's own files: it runs in another process, which a locked device or a newer file would
/// stop, and it would have to know how the app saves. So the app keeps this one small file in the app group's folder,
/// `Store.glance`, and a widget draws only from it.
///
/// It holds no more than the widgets can show. When the person turns words off in Settings, `showsWords` is false and no
/// item holds a title, so a widget cannot show what the file does not have.
nonisolated struct GlanceSnapshot: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Hashable, Identifiable, Sendable {
        let id: UUID
        /// The result's title, or nil when the person keeps words out of widgets.
        var title: String?
        var made: Date
        var isPinned: Bool
        /// How many things are attached to it, with the attachments module. Zero without it.
        var attachments: Int
    }

    var version = Store.glance.version
    /// The pinned results first, the one pinned last on top, then the newest, as many as a widget can use.
    var items: [Item]
    /// How many results there are. `items` holds fewer when there are more than `longest`.
    var total: Int
    /// Whether the person lets widgets show a result's words.
    var showsWords: Bool

    /// The most results one widget can use. A widget draws fewer when its size holds fewer, so a larger one needs no more.
    static let longest = 8
    /// The longest title kept, which is more than any widget shows.
    static let longestTitle = 200

    /// What the widgets should show for `entries`, newest first. `pinned` is when each pinned result was pinned.
    static func make(
        from entries: [Entry], pinned: [Entry.ID: Date] = [:], attachments: [Entry.ID: Int] = [:], showsWords: Bool
    ) -> GlanceSnapshot {
        let stuck = entries.filter { pinned[$0.id] != nil }.sorted { pinned[$0.id]! > pinned[$1.id]! }
        let rest = entries.filter { pinned[$0.id] == nil }
        let items = (stuck + rest).prefix(longest).map { entry in
            Item(
                id: entry.id, title: showsWords ? String(entry.title.prefix(longestTitle)) : nil, made: entry.created,
                isPinned: pinned[entry.id] != nil, attachments: attachments[entry.id] ?? 0)
        }
        return GlanceSnapshot(items: Array(items), total: entries.count, showsWords: showsWords)
    }
}

extension GlanceSnapshot {
    /// The results in the order a widget draws them, with the one the person chose in its settings first. A result that is
    /// no longer in the snapshot, such as one the person deleted, leaves the order as it was: the widget shows the newest
    /// and never an empty spot.
    func items(chosen: Item.ID?) -> [Item] {
        guard let chosen, let index = items.firstIndex(where: { $0.id == chosen }) else { return items }
        var ordered = items
        ordered.insert(ordered.remove(at: index), at: 0)
        return ordered
    }
}

/// The snapshot's file in the app group's folder, which the app and every widget name by the same id.
///
/// The app writes it, protected until first unlock so a widget can read it on a locked device, and a widget only reads. A
/// file that is missing, newer than this build, or cannot be read is no snapshot, and the widget shows its empty state.
nonisolated enum GlanceFile {
    static let name = "glance.json"
    /// The widget's kind, which the app names to reload it and the widget names to be reloaded.
    static let kind = "product"

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "glance")

    /// Nil where this build has no app group, such as an unsigned Mac build: nothing is shared then and nothing is written.
    ///
    /// A Mac answers with a folder whether the build has the group or not, and touching that folder without it makes the system
    /// ask the person whether the app may read another app's data. So a Mac build reads its own entitlement first.
    static var url: URL? {
        #if os(macOS)
        let mine = SecTaskCreateFromSelf(nil).flatMap { SecTaskCopyValueForEntitlement($0, "com.apple.security.application-groups" as CFString, nil) }
        guard (mine as? [String])?.contains(Product.appGroup) == true else { return nil }
        #endif
        let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Product.appGroup)  // not stored: Store.glance names it
        return group?.appending(path: name)
    }

    @discardableResult
    static func write(_ snapshot: GlanceSnapshot, to url: URL? = GlanceFile.url) -> Bool {
        guard let url else { return false }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let file = VersionedFile(
                url: url, version: Store.glance.version, protection: Store.glance.protection?.writingOptions ?? [], upgrades: [])
            try file.write(encoder.encode(snapshot))
            // A copy the app writes again at launch has no place in a backup. A new file from an atomic write loses the mark,
            // so it is set each time.
            var written = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try written.setResourceValues(values)
            return true
        } catch {
            log.error("Write glance failed. \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    static func read(from url: URL? = GlanceFile.url) -> GlanceSnapshot? {
        guard let url, let data = try? Data(contentsOf: url),
            let snapshot = try? JSONDecoder().decode(GlanceSnapshot.self, from: data),
            snapshot.version <= Store.glance.version
        else { return nil }
        return snapshot
    }

    /// Removes the file. True when nothing is left.
    @discardableResult
    static func erase(at url: URL? = GlanceFile.url) -> Bool {
        guard let url else { return true }
        return Storage.remove([url])
    }
}
#endif
