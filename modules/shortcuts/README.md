# Keyboard shortcuts

Add `shortcuts` to a product with macOS. In Settings > General, choose a key combination in Start from anywhere. When the app is running, pressing and releasing that shortcut brings it forward and runs the same task as Start in the File menu. The task still waits for first run to finish and for any current work to end.

The recorder starts empty and uses the system keyboard layout. If it reports a conflict, choose another combination. Clear the field or use Erase Everything to remove the shortcut. Export Your Data includes it in settings. The recorder uses the app's local UserDefaults and its own localized controls. The shortcut stays on this Mac, and the app sends it nowhere. The app's privacy manifest already covers its own UserDefaults. The module adds no entitlement or permission prompt. The shortcut works while the app runs in the background and stops when the app quits.

The app includes the original MIT license in Acknowledgements. KeyboardShortcuts and the recorder are Mac only, with the workshop's macOS 26 deployment target.

Sources checked 2026-12-20: [KeyboardShortcuts README](https://github.com/sindresorhus/KeyboardShortcuts/blob/772133d9dbe800fdac0473226822994c5c162c58/readme.md), [Apple Keyboards guidance](https://developer.apple.com/design/human-interface-guidelines/keyboards), and [AppKit activation](https://developer.apple.com/documentation/appkit/nsapplication/activate()).
