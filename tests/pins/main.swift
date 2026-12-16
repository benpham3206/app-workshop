// The rules of the pins module's shelf, run on a Mac with no simulator and no test host.
//
// tests/generation/test_pins.py compiles this with Entry.swift, Stores.swift, VersionedFile.swift, and App/Pins.swift,
// and runs it. AppTests/PinsTests.swift holds the same rules for the app's own test run, and adds what needs a
// FirstTask, an UndoManager, Erase Everything, and the export. Each line this prints is `ok name` or `FAIL name: why`.
import Foundation

var failed = 0

func rule(_ name: String, _ body: () -> String?) {
    if let why = body() {
        print("FAIL \(name): \(why)")
        failed += 1
    } else {
        print("ok \(name)")
    }
}

func defaults() -> UserDefaults {
    UserDefaults(suiteName: "pins-runner-\(UUID().uuidString)")!
}

func results(_ titles: String...) -> [Entry] {
    titles.map { Entry(title: $0) }
}

func moment(_ minutes: Double) -> Date {
    Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60)
}

func titles(_ entries: [Entry]) -> String {
    entries.map(\.title).joined(separator: ",")
}

/// The first line that is not as it should be, or nil.
func expect(_ got: String, _ wanted: String) -> String? {
    got == wanted ? nil : "got \(got), wanted \(wanted)"
}

rule("pinned-first-latest-on-top") {
    let entries = results("d", "c", "b", "a")
    let shelf = PinShelf(defaults: defaults())
    shelf.pin(entries[3].id, at: moment(1))
    shelf.pin(entries[1].id, at: moment(2))
    return expect(titles(shelf.ordered(entries)), "c,a,d,b")
}

rule("two-pins-at-one-moment-keep-the-newer-result-first") {
    let entries = results("c", "b", "a")
    let shelf = PinShelf(defaults: defaults())
    shelf.pin(entries[2].id, at: moment(1))
    shelf.pin(entries[0].id, at: moment(1))
    return expect(titles(shelf.ordered(entries)), "c,a,b")
}

rule("the-rest-stay-newest-first") {
    let entries = results("e", "d", "c", "b", "a")
    let shelf = PinShelf(defaults: defaults())
    shelf.pin(entries[2].id)
    return expect(titles(shelf.ordered(entries)), "c,e,d,b,a")
}

rule("nothing-pinned-leaves-the-order") {
    let entries = results("c", "b", "a")
    return expect(titles(PinShelf(defaults: defaults()).ordered(entries)), "c,b,a")
}

rule("unpinning-returns-the-result-to-its-place") {
    let entries = results("c", "b", "a")
    let shelf = PinShelf(defaults: defaults())
    shelf.pin(entries[2].id)
    shelf.unpin(entries[2].id)
    return expect(titles(shelf.ordered(entries)), "c,b,a")
}

rule("a-second-pin-keeps-the-time") {
    let shelf = PinShelf(defaults: defaults())
    let id = Entry.ID()
    shelf.pin(id, at: moment(1))
    shelf.pin(id, at: moment(9))
    return shelf.pinned[id] == moment(1) ? nil : "the time moved"
}

rule("a-search-keeps-the-order") {
    let entries = results("tea 4", "coffee 3", "tea 2", "tea 1")
    let shelf = PinShelf(defaults: defaults())
    shelf.pin(entries[3].id, at: moment(1))
    shelf.pin(entries[1].id, at: moment(2))
    return expect(titles(shelf.ordered(entries).matching("tea")), "tea 1,tea 4,tea 2")
}

rule("a-delete-removes-the-result-the-row-shows") {
    let entries = results("d", "c", "b", "a")
    let shelf = PinShelf(defaults: defaults())
    shelf.pin(entries[3].id)
    return expect(titles(shelf.ordered(entries).shown(at: [0], matching: "")), "a")
}

rule("a-delete-while-searching-means-the-filtered-rows") {
    let entries = results("tea 3", "coffee 2", "tea 1")
    let shelf = PinShelf(defaults: defaults())
    shelf.pin(entries[2].id)
    return expect(titles(shelf.ordered(entries).shown(at: [1], matching: "tea")), "tea 3")
}

rule("a-removed-result-takes-its-pin-and-undo-brings-it-back") {
    let key = Store.Key.pinned
    let store = defaults()
    let shelf = PinShelf(defaults: store)
    let entries = results("b", "a")
    shelf.pin(entries[1].id, at: moment(5))

    shelf.follow([entries[0].id], readable: true)
    if !shelf.pinned.isEmpty { return "the pin of a removed result stayed" }
    if store.object(forKey: key) != nil { return "the key of a removed result's pin stayed" }

    let back = Entry.ID()
    shelf.restore(from: entries[1].id, to: back)
    if shelf.pinned != [back: moment(5)] { return "Undo did not put the pin on the new result with its old time" }
    if PinShelf(defaults: store).pinned != [back: moment(5)] { return "the pin Undo brought back was not saved" }
    return nil
}

rule("an-undo-heard-before-the-removal-moves-the-pin") {
    let shelf = PinShelf(defaults: defaults())
    let old = Entry.ID()
    let new = Entry.ID()
    shelf.pin(old, at: moment(1))
    shelf.restore(from: old, to: new)
    return shelf.pinned == [new: moment(1)] ? nil : "the pin did not move"
}

rule("an-undo-that-two-windows-report-pins-once") {
    let shelf = PinShelf(defaults: defaults())
    let old = Entry.ID()
    let new = Entry.ID()
    shelf.pin(old, at: moment(1))
    shelf.follow([], readable: true)
    shelf.restore(from: old, to: new)
    shelf.follow([new], readable: true)
    // The person lets the result go, and the second window reports the same Undo.
    shelf.unpin(new)
    shelf.restore(from: old, to: new)
    return shelf.pinned.isEmpty ? nil : "the Undo pinned the result again"
}

rule("nothing-is-forgotten-while-the-results-cannot-be-read") {
    let store = defaults()
    let shelf = PinShelf(defaults: store)
    shelf.pin(Entry.ID(), at: moment(1))
    shelf.pin(Entry.ID(), at: moment(2))
    shelf.follow([], readable: false)
    if shelf.pinned.count != 2 { return "a pin was forgotten while the results were unknown" }
    return PinShelf(defaults: store).pinned.count == 2 ? nil : "a pin was not kept in the saved key"
}

rule("a-relaunch-forgets-a-pin-whose-result-is-gone-once-they-can-be-read") {
    let store = defaults()
    let entries = results("b", "a")
    let shelf = PinShelf(defaults: store)
    shelf.pin(entries[1].id, at: moment(1))
    shelf.pin(Entry.ID(), at: moment(2))
    let relaunched = PinShelf(defaults: store)
    relaunched.follow(entries.map(\.id), readable: true)
    return relaunched.pinned == [entries[1].id: moment(1)] ? nil : "got \(relaunched.pinned.count) pins"
}

rule("pins-survive-a-relaunch-with-their-times") {
    let store = defaults()
    let id = Entry.ID()
    PinShelf(defaults: store).pin(id, at: moment(3))
    return PinShelf(defaults: store).pinned == [id: moment(3)] ? nil : "the pin or its time was lost"
}

rule("erase-removes-every-pin-and-the-key") {
    let store = defaults()
    let shelf = PinShelf(defaults: store)
    shelf.pin(Entry.ID())
    shelf.pin(Entry.ID())
    shelf.erase()
    if !shelf.pinned.isEmpty { return "pins stayed in memory" }
    return store.object(forKey: Store.Key.pinned) == nil ? nil : "the key stayed"
}

rule("erase-forgets-what-undo-could-bring-back") {
    let shelf = PinShelf(defaults: defaults())
    let old = Entry.ID()
    shelf.pin(old)
    shelf.follow([], readable: true)
    shelf.erase()
    shelf.restore(from: old, to: Entry.ID())
    return shelf.pinned.isEmpty ? nil : "a pin came back after Erase Everything"
}

rule("unpinning-the-last-result-leaves-no-key") {
    let store = defaults()
    let shelf = PinShelf(defaults: store)
    let id = Entry.ID()
    shelf.pin(id)
    shelf.unpin(id)
    return store.object(forKey: Store.Key.pinned) == nil ? nil : "an empty key stayed"
}

rule("a-value-of-another-kind-is-no-pins") {
    let store = defaults()
    store.set("saved", forKey: Store.Key.pinned)
    if !PinShelf(defaults: store).pinned.isEmpty { return "a string was read as pins" }
    store.set(["not an id": 1.0], forKey: Store.Key.pinned)
    return PinShelf(defaults: store).pinned.isEmpty ? nil : "a key that is no id was read as a pin"
}

rule("the-store-declares-the-pins-key") {
    if Store.pins.keys != [Store.Key.pinned] { return "the key is not in the store's list" }
    if Store.pins.file != nil || Store.pins.folder != nil { return "pins have a file" }
    if !Store.pins.isInThisApp { return "the store says the app has no pins" }
    return Store.pins.travelsInBackup ? nil : "pins do not travel with their results"
}

exit(failed == 0 ? 0 : 1)
