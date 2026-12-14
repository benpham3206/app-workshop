// Scratch only: does this machine keep the backup exclusion that the starter writes and reads back?
import Foundation

func probe(_ base: URL, _ label: String) {
    let parent = base.appending(path: "probe-\(UUID().uuidString)", directoryHint: .isDirectory)
    let folder = parent.appending(path: "Crash Reports", directoryHint: .isDirectory)
    let file = folder.appending(path: "1765638181 Crash.json")
    print("== \(label): \(folder.path())")
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: file, options: .atomic)
    } catch {
        print("cannot create: \(error)")
        return
    }
    for url in [folder, file] {
        do {
            var writable = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try writable.setResourceValues(values)
            var fresh = url
            fresh.removeAllCachedResourceValues()
            let read = try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
            let other = URL(filePath: url.path(percentEncoded: false))
            let read2 = try other.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
            print("\(url.lastPathComponent): set ok, read back \(String(describing: read)), by path \(String(describing: read2))")
        } catch {
            print("\(url.lastPathComponent): \(error)")
        }
        var names = [CChar](repeating: 0, count: 4096)
        let size = listxattr(url.path(percentEncoded: false), &names, names.count, 0)
        let list = size > 0 ? String(decoding: names.prefix(size).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            .split(separator: "\0").joined(separator: " ") : "none"
        print("  xattrs: \(list)")
    }
    try? FileManager.default.removeItem(at: parent)
}

probe(URL.temporaryDirectory, "temporary directory")
probe(URL.homeDirectory, "home")
probe(URL.applicationSupportDirectory, "application support")
