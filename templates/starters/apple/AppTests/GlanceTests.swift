#if MODULE_WIDGETS
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

struct GlanceTests {
    /// The shared file sits where a widget on a locked device can read it, so it must hold no words the person turned off,
    /// and Erase Everything must leave nothing of it.
    @Test func theSharedFileHoldsNoTitleWithWordsOffAndEraseLeavesNothing() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "glance-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: GlanceFile.name)

        let entries = [Entry(title: "Private diagnosis notes"), Entry(title: "Second private title")]
        let snapshot = GlanceSnapshot.make(from: entries, showsWords: false)
        #expect(GlanceFile.write(snapshot, to: file))

        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.localizedCaseInsensitiveContains("private"))
        #expect(GlanceFile.read(from: file)?.items.count == 2)

        #expect(GlanceFile.erase(at: file))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(GlanceFile.read(from: file) == nil)
    }
}
#endif
