#if !os(watchOS)
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// The list of stores is whole, Erase Everything leaves nothing behind, and the export holds what
/// the person saved.
@Suite(.needsAnUnlockedScreen)
struct YourDataTests {
    /// Stores of their own: a temporary Application Support folder and a defaults suite.
    struct Sandbox {
        let storage: Storage
        let reports: CrashReports

        init() throws {
            let support = URL.temporaryDirectory.appending(path: "your-data-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let suite = "your-data-\(UUID().uuidString)"
            storage = Storage(support: support, suite: suite)
            reports = CrashReports(folder: support.appending(path: Store.crashReports.folder!), suite: suite) { _, _ in }
        }

        var results: EntryStore { EntryStore(file: storage.url(Store.results.file!)) }

        /// Every file under Application Support, by its path from there.
        func files() throws -> Set<String> {
            let paths = try FileManager.default.subpathsOfDirectory(atPath: storage.support.path(percentEncoded: false))
            return Set(
                paths.filter { path in
                    var isFolder: ObjCBool = false
                    FileManager.default.fileExists(atPath: storage.url(path).path(percentEncoded: false), isDirectory: &isFolder)
                    return !isFolder.boolValue
                })
        }

        func keys() -> Set<String> {
            Set((UserDefaults.standard.persistentDomain(forName: storage.suite!) ?? [:]).keys)
        }

        /// Saves through the app's own code, one write of each kind the test can reach.
        func use() async throws {
            try StoresTests.versionOne.write(to: results.file)
            _ = results.load()  // An upgrade writes a second file and renames it.
            results.save(StoresTests.entries)
            #if MODULE_SYNC_CLOUDKIT
            // The token and the store's own file, the two kinds of write the sync folder gets.
            _ = SyncedResults(storage: storage).save(from: [], to: StoresTests.entries)
            #endif
            await reports.startAndWait()
            await reports.set(true)
            await reports.receive([.init(start: .now, kinds: ["Crash"], data: Data("{}".utf8))], receivedAt: .now)
            #if MODULE_FIRST_RUN
            try Data("not the answers".utf8).write(to: storage.url(Store.answers.file!))
            let answers = FirstRunStore(file: storage.url(Store.answers.file!))
            _ = answers.load()  // Sets the broken file aside, a third name.
            answers.save(.init(answers: ["name": .text("Sam")]))
            #endif
            #if MODULE_BADGES
            BadgeShelf(defaults: storage.defaults).record()
            #endif
            #if MODULE_PINS
            PinShelf(defaults: storage.defaults).pin(Entry.ID())
            #endif
            #if MODULE_COMMERCE_STOREKIT2
            let purchases = PurchaseStore(file: storage.url(Store.purchases.file!))
            try Data("not purchases".utf8).write(to: purchases.file)
            _ = purchases.load()  // Sets the broken file aside, a second name.
            purchases.save(.init(trust: .answered(at: .now)))
            #endif
            #if SENSORS
            let sensor = Sensor(id: "test", name: "Test", symbol: "sensor", purpose: "Test") { true }
            SensorSwitches(store: storage.defaults).turn(sensor, on: true)
            #endif
        }

        /// Puts something in every file, folder, and key the list declares, whatever wrote it.
        func fillEveryStore() throws {
            for store in Store.allCases {
                for file in store.files where !FileManager.default.fileExists(atPath: storage.url(file).path(percentEncoded: false)) {
                    try Data("{}".utf8).write(to: storage.url(file))
                }
                if let folder = store.folder {
                    try FileManager.default.createDirectory(at: storage.url(folder), withIntermediateDirectories: true)
                    let name = CrashReports.fileName(start: .now, kinds: ["Hang"])
                    try Data("{}".utf8).write(to: storage.url(folder).appending(path: name))
                }
                for key in store.keys { storage.defaults.set("saved", forKey: key) }
            }
        }
    }

    /// What the app writes and the list does not name, Erase Everything leaves behind.
    @Test func everyFileAndKeyTheAppWritesIsInTheList() async throws {
        let app = try Sandbox()

        try await app.use()

        #expect(!(try app.files()).isEmpty)
        let declared = Set(Store.allCases.flatMap(\.files))
        let folders = Store.allCases.compactMap(\.folder)
        #expect(try app.files().filter { file in !declared.contains(file) && !folders.contains { file.hasPrefix($0 + "/") } } == [])
        #expect(app.keys().subtracting(Store.allCases.flatMap(\.keys)) == [])
    }

    @Test func eraseEverythingLeavesNothingInAnyStore() async throws {
        let app = try Sandbox()
        let task = FirstTask(store: app.results) { "new" }
        await task.start().value
        try app.fillEveryStore()
        for store in Store.allCases {
            let files = try app.files()
            let holdsFile = store.files.contains(where: files.contains) || store.folder.map { folder in files.contains { $0.hasPrefix(folder) } } == true
            #expect(holdsFile || !app.keys().isDisjoint(with: store.keys), "\(store.rawValue) holds nothing to erase")
        }

        let eraser = Eraser()
        await eraser.erase(Holdings(task: task, storage: app.storage, crashReports: app.reports))

        #expect(eraser.phase == .idle)
        #expect(task.entries.isEmpty)
        #expect(try app.files() == [])
        #expect(app.keys() == [])
        #expect(!app.reports.isOn)
    }

    private func exported(_ app: Sandbox) throws -> [String: Any] {
        let data = try ExportFile(storage: app.storage).data()
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func theExportHoldsEveryResultAndSetting() throws {
        let app = try Sandbox()
        try StoresTests.versionOne.write(to: app.results.file)
        app.storage.defaults.set(false, forKey: Store.Key.mascotShown)

        let export = try exported(app)

        let results = try #require(export["results"] as? [[String: Any]])
        #expect(results.map { $0["title"] as? String } == StoresTests.entries.map(\.title))
        #expect(results.map { $0["id"] as? String } == StoresTests.entries.map(\.id.uuidString))
        #expect(results.first?["created"] as? String == StoresTests.entries.first?.created.ISO8601Format())
        #expect((export["settings"] as? [String: Any])?[Store.Key.mascotShown] as? Bool == false)
        #expect(export["format"] as? Int == ExportFile.format)
    }
}
#endif
