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

    /// The names in `files` that the list does not declare.
    private func undeclared(_ files: Set<String>) -> [String] {
        let declared = Set(Store.allCases.flatMap(\.files))
        let folders = Store.allCases.compactMap(\.folder)
        return files.filter { file in !declared.contains(file) && !folders.contains { file.hasPrefix($0 + "/") } }.sorted()
    }

    @Test func everyFileAndKeyTheAppWritesIsInTheList() async throws {
        let app = try Sandbox()

        try await app.use()

        #expect(!(try app.files()).isEmpty)
        #expect(undeclared(try app.files()) == [])
        #expect(app.keys().subtracting(Store.allCases.flatMap(\.keys)) == [])
    }

    nonisolated static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    @Test(.disabled(if: isSimulator, "A Simulator reports no protection class. A Mac and a device check it."))
    func aSavedFileHasTheClassItsStoreDeclares() async throws {
        let app = try Sandbox()

        try await app.use()

        var checked = 0
        for file in try app.files() {
            guard
                let store = Store.allCases.first(where: { store in
                    file == store.file || store.folder.map { file.hasPrefix($0 + "/") } == true
                }), let declared = store.protection
            else { continue }
            let attributes = try FileManager.default.attributesOfItem(atPath: app.storage.url(file).path(percentEncoded: false))
            #expect(attributes[.protectionKey] as? FileProtectionType == declared, "\(file)")
            checked += 1
        }
        #expect(checked >= 2)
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

    @Test func aReportThatCannotBeDeletedIsSaidSo() async throws {
        let app = try Sandbox()
        await app.reports.set(true)
        await app.reports.receive([.init(start: .now, kinds: ["Crash"], data: Data("{}".utf8))], receivedAt: .now)
        let folder = app.storage.url(Store.crashReports.folder!)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path(percentEncoded: false))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path(percentEncoded: false)) }

        let eraser = Eraser()
        await eraser.erase(Holdings(task: FirstTask(store: app.results), storage: app.storage, crashReports: app.reports))

        #expect(eraser.phase == .failed)
        #expect(app.reports.deletionFailed)
        // The record of what is still to delete stays, so the next launch tries again.
        #expect(app.storage.defaults.bool(forKey: Store.Key.crashReportsDeleteFolder))
        #expect(!app.reports.isOn)
    }

    @Test func eraseStopsRunningWorkAndTakesUndoWithIt() async throws {
        let app = try Sandbox()
        let task = FirstTask(store: app.results) { "kept" }
        await task.start().value
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        task.remove(try #require(task.entries.first), undo: undo)
        undo.endUndoGrouping()
        #expect(undo.canUndo)

        task.start()  // This work ignores cancellation and returns a result.
        _ = await task.erase()

        #expect(!undo.canUndo)
        #expect(task.entries.isEmpty)
        #expect(task.phase == .idle)
        #expect(try app.files() == [])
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

    /// While the disk is full, the file holds a deleted result and not the new one. The export says what the screen says.
    @Test func theExportHoldsWhatIsOnScreenWhileASaveIsOwed() async throws {
        let app = try Sandbox()
        app.results.save(StoresTests.entries)
        let disk = FirstTaskTests.FullDisk()
        disk.kept = StoresTests.entries
        let task = FirstTask(store: disk) { "not saved yet" }
        let holdings = Holdings(task: task, storage: app.storage, crashReports: app.reports)
        func titles() throws -> [String] {
            let export = try #require(try JSONSerialization.jsonObject(with: holdings.export.data()) as? [String: Any])
            return try #require(export["results"] as? [[String: Any]]).compactMap { $0["title"] as? String }
        }
        #expect(try titles() == StoresTests.entries.map(\.title))

        disk.isFull = true
        await task.start().value
        let deleted = try #require(StoresTests.entries.first)
        task.remove(deleted)

        #expect(task.save == .owed)
        #expect(try titles() == task.entries.map(\.title))
        #expect(try titles().contains("not saved yet"))
        #expect(try !titles().contains(deleted.title))
    }

    /// A store a product adds can keep a date or data, and neither has a JSON form.
    @Test func aPreferenceWithNoJSONFormIsStillExported() throws {
        let app = try Sandbox()
        app.storage.defaults.set(Date(timeIntervalSince1970: 0), forKey: Store.Key.reminderMinute)
        app.storage.defaults.set(["seen": [Data("hi".utf8)]], forKey: Store.Key.badgesEarned)

        let settings = try #require(try exported(app)["settings"] as? [String: Any])

        #expect(settings[Store.Key.reminderMinute] as? String == "1970-01-01T00:00:00Z")
        #expect((settings[Store.Key.badgesEarned] as? [String: [String]])?["seen"] == ["aGk="])
    }

    @Test func theExportHoldsAFileThisBuildCannotReadByteForByte() throws {
        let app = try Sandbox()
        let newer = Data(#"{"version":3,"entries":[],"folders":["a"]}"#.utf8)
        try newer.write(to: app.results.file)

        let export = try exported(app)

        let files = try #require(export["files"] as? [[String: String]])
        #expect(files.map { $0["name"] } == [Store.results.file])
        #expect(files.first.flatMap { $0["base64"] }.flatMap { Data(base64Encoded: $0) } == newer)
        #expect(try Data(contentsOf: app.results.file) == newer)
    }

    /// A file that could not be read is set aside again each time it breaks. Every copy is a person's data, so the
    /// export holds each one and Erase Everything removes each one.
    @Test func everyUnreadableCopyIsExportedAndErased() async throws {
        let app = try Sandbox()
        let name = try #require(Store.results.file)
        let kept = (1...3).map { VersionedFile.asideName(name, copy: $0) }
        for (number, copy) in kept.enumerated() { try Data("break \(number + 1)".utf8).write(to: app.storage.url(copy)) }

        let files = try #require(try exported(app)["files"] as? [[String: String]])
        for (number, copy) in kept.enumerated() {
            let held = files.first { $0["name"] == copy }
            #expect(held.flatMap { $0["base64"] }.flatMap { Data(base64Encoded: $0) } == Data("break \(number + 1)".utf8), "\(copy) is not in the export")
        }

        let eraser = Eraser()
        await eraser.erase(Holdings(task: FirstTask(store: app.results), storage: app.storage, crashReports: app.reports))

        #expect(eraser.phase == .idle)
        #expect(try app.files() == [])
    }

    /// A later version, or one without the sync option, still holds what an earlier one saved in `Sync/`: it exports it
    /// whole and leaves out the token, and Erase Everything removes the folder.
    @Test func whatAVersionWithSyncSavedIsExportedWholeAndErased() async throws {
        let app = try Sandbox()
        let folder = app.storage.url(Store.sync.folder!)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = Data(#"{"version":9,"scope":{"environment":"unknown"}}"#.utf8)
        try saved.write(to: folder.appending(path: "sync-unknown.json"))
        try Data("a-token".utf8).write(to: folder.appending(path: Store.installationToken))

        let export = try exported(app)

        let files = try #require(export["files"] as? [[String: String]])
        #expect(files.map { $0["name"] } == ["Sync/sync-unknown.json"], "the token is not the person's")
        #expect(files.first.flatMap { $0["base64"] }.flatMap { Data(base64Encoded: $0) } == saved)

        let task = FirstTask(store: app.results)
        let eraser = Eraser()
        await eraser.erase(Holdings(task: task, storage: app.storage, crashReports: app.reports))

        #expect(eraser.phase == .idle)
        #expect(try app.files() == [])
        #expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
    }

    @Test func theShareSheetGetsTheSameExport() async throws {
        let app = try Sandbox()
        app.results.save(StoresTests.entries)
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let item = DataExport(name: "data", storage: app.storage) { try ExportFile(storage: app.storage).data(exported: when) }

        #if MODULE_ATTACHMENTS
        // A zip. `AttachmentsTests` reads what is in it.
        let shared = try await item.exported(as: .zip)
        #expect(shared.starts(with: Data("PK".utf8)))
        #expect(shared.range(of: Data("data.json".utf8)) != nil)
        #else
        let shared = try await item.exported(as: .json)
        #expect(shared == (try ExportFile(storage: app.storage).data(exported: when)))
        #endif
    }

    @Test func theConfirmationNamesWhatEachStoreInThisAppHolds() {
        for store in Store.allCases where store.isInThisApp {
            #expect(Eraser.message.contains(String(localized: store.holds)), "\(store.rawValue)")
        }
    }
}
#endif
