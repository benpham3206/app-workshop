#if MODULE_SHORTCUTS
#if os(macOS)
import AppKit
import KeyboardShortcuts
import SwiftUI

struct StartShortcut: View {
    private static let name = KeyboardShortcuts.Name("startTask")

    var body: some View {
        Section {
            KeyboardShortcuts.Recorder("Start from anywhere", name: Self.name)
        }
    }

    static var recorded: KeyboardShortcuts.Shortcut? { name.shortcut }

    static func clear() {
        name.shortcut = nil
    }

    static func register(task: FirstTask, firstRunIsDone: @escaping () -> Bool) {
        KeyboardShortcuts.onKeyUp(for: name) {
            if NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
                NSApp.activate()
            } else {
                // Reopen the app's usual window when the person has closed all windows.
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init())
            }
            guard firstRunIsDone(), task.canStart else { return }
            task.start()
        }
    }
}
#endif
#endif
