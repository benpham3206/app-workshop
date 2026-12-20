# Changes from upstream Receptor

Source: https://github.com/flewgg/Receptor at commit `a1cee908ca186132e77b734f9c883dc1f7631c21`.
Files copied from `Receptor/Multitouch/*.swift`. `LICENSE` is unchanged.

## Manifest

- Added `Package.swift` for macOS 26 with one library product, `Multitouch`.

## Source edits

- `MultitouchContact.swift`: marked `MultitouchContact`, `Phase`, `isTouching`, `isHovering`, and stored properties `public`.
- `MultitouchDevice.swift`: marked `MultitouchDevice`, its stored properties, and `placeholder` `public`.
- `MultitouchFrame.swift`: marked `MultitouchFrame` and its stored properties `public`.
- `MultitouchSupport.swift`: imported `Darwin`; made `dlopen` symbol lookups return optionals instead of calling `fatalError`; added optional lookups for `MTUnregisterContactFrameCallback` and `MTDeviceStop`; added `isLoaded`.
- `MultitouchListener.swift`: marked `MultitouchListener`, `FrameHandler`, `shared`, `devices`, and `start(handler:)` `public`; made `shared` and `init` failable so a missing framework returns `nil` instead of crashing; made `start(handler:)` guard against repeated starts and missing symbols; added `stop()` to clear the handler and stop/unregister devices when those symbols exist; guarded `contactFrameCallback` against a `nil` pointer or negative count; guarded `productName(of:)` against a zero IOKit service handle; replaced `ProcessInfo.processInfo.systemUptime` with `Date.now.timeIntervalSinceReferenceDate` to avoid the boot-time required-reason API; noted the `NSLock` guard for `unchecked-sendable`.
- `MultitouchRecordDecoder.swift`: unchanged.
