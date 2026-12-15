import Foundation
import Testing

/// Whether this Mac or device is locked. Results and answers are saved so that a locked one cannot open them, so a
/// test that reads such a file back fails there, with nothing wrong in the app.
nonisolated enum ScreenLock {
    /// True when a file protected like the results can be written and then not read. The file is asked, and not the
    /// screen, because the file is what the tests need.
    static let closesFiles: Bool = {
        let file = URL.temporaryDirectory.appending(path: "screen-lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            try Data("open".utf8).write(to: file, options: .completeFileProtectionUnlessOpen)
        } catch {
            return false
        }
        do {
            _ = try Data(contentsOf: file)
            return false
        } catch {
            return (error as? CocoaError)?.code == .fileReadNoPermission
        }
    }()
}

extension Trait where Self == ConditionTrait {
    /// For a suite that saves a file and reads it back. `scripts/run.sh` looks for these words in the log and does
    /// not report the run as passed.
    static var needsAnUnlockedScreen: Self {
        .disabled(if: ScreenLock.closesFiles, "The screen is locked, so the app's protected files cannot be opened.")
    }
}
