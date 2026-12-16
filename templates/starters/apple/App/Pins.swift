#if MODULE_PINS
import Foundation
import Observation

/// Which results the person pinned, and when each was pinned.
///
/// A pin is the person's own order, so it is not a field of `Entry`: the results file has the same form with this
/// module on or off, and the sync records do not change. Pins stay on this device, in UserDefaults under
/// `Store.Key.pinned`, as each result's id and the time it was pinned in seconds since 1970.
@Observable
final class PinShelf {
    /// When each pinned result was pinned, by result id.
    private(set) var pinned: [Entry.ID: Date]
    /// The pins of results removed since launch, so Undo can put each back on the result it restores. Nothing saves it,
    /// because nothing can undo after a relaunch.
    @ObservationIgnored private var held: [Entry.ID: Date] = [:]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // `as?`, so a value of another kind under the key is no pins and not a crash.
        let saved = defaults.dictionary(forKey: Store.Key.pinned) as? [String: Double] ?? [:]
        // Two spellings of one id keep the later time.
        pinned = Dictionary(
            saved.compactMap { id, time in UUID(uuidString: id).map { ($0, Date(timeIntervalSince1970: time)) } },
            uniquingKeysWith: max)
    }

    func isPinned(_ id: Entry.ID) -> Bool {
        pinned[id] != nil
    }

    /// Pins a result. A result that is pinned already keeps its time, so two windows that report one swipe change nothing.
    func pin(_ id: Entry.ID, at date: Date = .now) {
        guard pinned[id] == nil else { return }
        pinned[id] = date
        save()
    }

    func unpin(_ id: Entry.ID) {
        guard pinned.removeValue(forKey: id) != nil else { return }
        save()
    }

    /// Pins a result that is not pinned, and unpins one that is. Returns whether it is pinned now.
    @discardableResult
    func toggle(_ id: Entry.ID, at date: Date = .now) -> Bool {
        if isPinned(id) {
            unpin(id)
            return false
        }
        pin(id, at: date)
        return true
    }

    /// The results in the order the list shows them: the pinned ones first, the one pinned last on top, and then the
    /// rest in the order they came in, which is newest first.
    ///
    /// The list and the delete both read this, and a delete at a row means the row this order puts there.
    func ordered(_ entries: [Entry]) -> [Entry] {
        guard !pinned.isEmpty else { return entries }
        var marked: [(entry: Entry, at: Date, row: Int)] = []
        var rest: [Entry] = []
        for (row, entry) in entries.enumerated() {
            if let at = pinned[entry.id] {
                marked.append((entry, at, row))
            } else {
                rest.append(entry)
            }
        }
        // Pinned at the same moment, the result that is newer is first.
        marked.sort { $0.at != $1.at ? $0.at > $1.at : $0.row < $1.row }
        return marked.map(\.entry) + rest
    }

    /// Forgets the pin of each result that is gone. Call it when the results change and when they become readable.
    ///
    /// Nothing is forgotten while `readable` is false. A locked device and a newer version's file show no results, and
    /// that means the results are unknown, not that they are gone. Every window reports, so a second call changes nothing.
    func follow(_ present: [Entry.ID], readable: Bool) {
        guard readable else { return }
        let here = Set(present)
        let gone = pinned.filter { !here.contains($0.key) }
        guard !gone.isEmpty else { return }
        for (id, date) in gone { held[id] = date }
        pinned = pinned.filter { here.contains($0.key) }
        save()
    }

    /// Moves a pin to the result that Undo brought back. `FirstTask.restoration` names the two ids. The pin keeps its time.
    func restore(from old: Entry.ID, to new: Entry.ID) {
        // The old id is still pinned when no window has reported its removal yet.
        guard let date = pinned.removeValue(forKey: old) ?? held[old] else { return }
        held[old] = nil
        pinned[new] = date
        save()
    }

    /// Forgets every pin, and what Undo could bring back. Erase Everything calls it.
    func erase() {
        pinned = [:]
        held = [:]
        defaults.removeObject(forKey: Store.Key.pinned)
    }

    /// With nothing pinned the key is removed, so Erase Everything and a person who unpins the last result leave nothing.
    private func save() {
        if pinned.isEmpty {
            defaults.removeObject(forKey: Store.Key.pinned)
        } else {
            defaults.set(
                Dictionary(uniqueKeysWithValues: pinned.map { ($0.key.uuidString, $0.value.timeIntervalSince1970) }),
                forKey: Store.Key.pinned)
        }
    }
}
#endif
