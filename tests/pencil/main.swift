import Foundation

/// The three rules that keep a person's drawing, run on their own so that a planted fault in `DrawingRules.swift` is noticed by a
/// test that needs no Xcode project. `AppTests/PencilTests.swift` checks the same promises through the files they are written to.
///
///     runner GROUP     runs one group and prints each rule that broke

var problems: [String] = []

func expect(_ condition: Bool, _ words: String) {
    if !condition { problems.append(words) }
}

let start = Date(timeIntervalSince1970: 1_800_000_000)

let groups: [(name: String, run: () -> Void)] = [
    (
        "a-newer-drawing-opens-to-look-at",
        {
            expect(DrawingRules.access(required: 5, supported: 4) == .lookOnly, "a drawing that needs version 5 must not be edited by version 4")
            expect(DrawingRules.access(required: 99, supported: 1) == .lookOnly, "a far newer drawing must not be edited")
            expect(DrawingRules.access(required: 4, supported: 4) == .edit, "a drawing at the supported version is edited")
            expect(DrawingRules.access(required: 1, supported: 5) == .edit, "an older drawing is edited")
            for access in [DrawingAccess.lookOnly, .unreadable] {
                var saves = DrawingSaves(access: access)
                saves.changed(at: start)
                expect(saves.wait(at: start) == nil, "a drawing that is looked at never waits to be written")
                expect(!saves.isDue(at: start + 60, strokes: 9, kept: true, leaving: true), "a drawing that is looked at is never written")
            }
        }
    ),
    (
        "leaving-the-screen-writes-at-once",
        {
            var saves = DrawingSaves(access: .edit)
            saves.changed(at: start)
            expect(!saves.isDue(at: start + 0.01, strokes: 1, kept: true, leaving: false), "a change inside the pause is not written yet")
            expect(saves.isDue(at: start + 0.01, strokes: 1, kept: true, leaving: true), "the app leaving the screen writes at once")
            saves.saved()
            expect(!saves.isDue(at: start + 1, strokes: 1, kept: true, leaving: true), "nothing is written when nothing changed")
        }
    ),
    (
        "a-drawing-nobody-drew-on-is-not-kept",
        {
            var saves = DrawingSaves(access: .edit)
            saves.changed(at: start)
            expect(!saves.isDue(at: start + 60, strokes: 0, kept: false, leaving: true), "a drawing with no stroke is not put on the result")
            expect(saves.isDue(at: start + 60, strokes: 1, kept: false, leaving: false), "the first stroke makes the drawing")
            expect(saves.isDue(at: start + 60, strokes: 0, kept: true, leaving: false), "a kept drawing that was cleared is written")
        }
    ),
]

let name = CommandLine.arguments.dropFirst().first ?? ""
if let group = groups.first(where: { $0.name == name }) {
    group.run()
    problems.forEach { print("BROKEN: \($0)") }
    exit(problems.isEmpty ? 0 : 1)
} else {
    print("No group named \(name).")
    exit(2)
}
