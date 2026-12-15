#if MEASURE
import Foundation

// The data set `make perf` starts the app with. Only the Measure build configuration compiles this
// file, so a Release build has no code that reads a launch argument. AppUITests/PerformanceTests.swift
// passes `-measure-entries <count>`.

extension AppResults {
    /// The store a measuring launch uses: one that holds the entries it asked for, or the standard one.
    static var launching: any ResultsStore {
        #if MODULE_SYNC_CLOUDKIT
        SyncedResults.measuring() ?? standard
        #else
        EntryStore.measuring() ?? standard
        #endif
    }
}

extension EntryStore {
    /// A store that holds `count` entries at each launch, or nil when the launch asked for none.
    ///
    /// The entries are written to a fixture file once. Each launch copies it over the working file,
    /// so every launch reads the same data and the results a run adds do not pile up. The file's name
    /// changes with the titles and the stored form, because a simulator keeps the app's caches from one build to the next.
    static func measuring(arguments: [String] = ProcessInfo.processInfo.arguments) -> EntryStore? {
        guard let flag = arguments.firstIndex(of: "-measure-entries"), flag + 1 < arguments.count,
            let count = Int(arguments[flag + 1]), count > 0
        else { return nil }
        let folder = URL.cachesDirectory.appending(path: "measure")
        let fixture = folder.appending(path: "entries-\(count)-\(Store.results.version)-\(Entry.measuringVersion).json")
        let working = EntryStore(file: folder.appending(path: "entries.json"))
        let files = FileManager.default
        if !files.fileExists(atPath: fixture.path(percentEncoded: false)) {
            EntryStore(file: fixture).save(Entry.measuring(count))
        }
        try? files.removeItem(at: working.file)
        try? files.copyItem(at: fixture, to: working.file)
        return working
    }
}

#if MODULE_SYNC_CLOUDKIT
extension SyncedResults {
    /// A store that holds `count` entries in the sync store at each launch, or nil when the launch asked for none.
    ///
    /// The first launch with the option moves the old file in, which happens once on a device, so this measures the
    /// launch after it: the fixture is a finished `Sync` folder, and each launch copies it over the working one. The
    /// token goes with it, so the file opens as this installation's. The fixture's name changes with the titles and the
    /// stored form.
    static func measuring(arguments: [String] = ProcessInfo.processInfo.arguments) -> SyncedResults? {
        guard let flag = arguments.firstIndex(of: "-measure-entries"), flag + 1 < arguments.count,
            let count = Int(arguments[flag + 1]), count > 0
        else { return nil }
        let root = URL.cachesDirectory.appending(path: "measure")
        let fixture = Storage(support: root.appending(path: "synced-\(count)-\(Store.sync.version)-\(Entry.measuringVersion)"))
        let working = Storage(support: root.appending(path: "synced-working"))
        let files = FileManager.default
        if !files.fileExists(atPath: fixture.url(Store.sync.folder!).path(percentEncoded: false)) {
            SyncedResults(storage: fixture).save(from: [], to: Entry.measuring(count))
        }
        try? files.removeItem(at: working.support)
        try? files.createDirectory(at: working.support, withIntermediateDirectories: true)
        try? files.copyItem(at: fixture.url(Store.sync.folder!), to: working.url(Store.sync.folder!))
        return SyncedResults(storage: working)
    }
}
#endif

extension Entry {
    /// Titles in several scripts and lengths, so rows wrap, shape right to left, and fall back to other fonts.
    private static let titles = [
        "A result with a long title that wraps onto a second line on a narrow screen and runs past it",
        "東京湾の朝の記録、潮の満ち引きと風向きの観察",
        "ملاحظات الاجتماع الأسبوعي حول خطة المشروع",
        "हिंदी में लिखा गया एक लंबा शीर्षक जो पूरी पंक्ति भरता है",
        "สรุปผลการทดลองภาษาไทยที่ไม่มีช่องว่างระหว่างคำ",
        "한국어로 쓴 결과 제목과 아주 긴 설명",
        "שורה בעברית עם מספרים 12345",
        "Ελληνικό αποτέλεσμα με τόνους και διαλυτικά",
        "Zürich, Łódź, résumé, naïve, façade",
        "👩🏽‍💻🌊 Emoji with skin tones and joiners",
        "Short",
    ]

    /// Changes when a title does.
    static var measuringVersion: Int { titles.joined().utf8.count }

    /// `count` entries, one minute apart, newest first.
    static func measuring(_ count: Int) -> [Entry] {
        let newest = Date(timeIntervalSinceReferenceDate: 800_000_000)
        return (0..<count).map { index in
            Entry(title: "\(titles[index % titles.count]) \(index + 1)", created: newest.addingTimeInterval(Double(-60 * index)))
        }
    }
}
#endif
