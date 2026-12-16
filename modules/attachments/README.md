# Attachments module

Use when a person wants to keep something with a result: the receipt, the sketch, the photo of how it looked before. Everything stays on the device, and the results list looks the same without it.

Other modules add kinds to it. Select `attachments` for files alone. A module for a drawing, a picture, a scan, a recording, or a place needs this one and brings the screen that makes it.

## What the starter gives you

Selecting this module adds an Attachments section to a result's detail on iPhone, iPad, and Mac:

- Add File opens the system's file browser and takes several files at once. The app keeps its own copy.
- Each attachment shows a small picture of itself, its name, and when it was added. A tap opens the system's preview. Share and Remove are in its context menu, and a swipe removes it too.
- Undo brings back a removed attachment. It also brings back every attachment of a removed result.
- Export Your Data becomes a zip that holds each attachment as the file it is, beside the JSON file that lists them. Erase Everything removes them.

## How it keeps them

`App/Attachments.swift` gives each attachment a folder of its own in Application Support, `Attachments/<result>/<attachment>/`, with `info.json` and the content. No list of them exists anywhere else, so none can disagree with the disk. An attachment is written under a name the app skips and renamed when every file is there, so a crash leaves a whole one or none.

A removed attachment waits in `Attachments/Removed` for an Undo, and the next launch deletes it. The app deletes only what a person removed. It never decides that an attachment has lost its result, because results can be out of sight while the device is locked or another account is signed in.

Attachments do not sync to the person's other devices in this version, also when the `sync` module is on. A device backup carries them.

## Add a kind

1. Write an extension of `AttachmentKind` in your module's own file with a `static let`: an id you never change, a title, a symbol, and the screen that makes one.
2. Add it to `AttachmentKind.all` in `App/AttachmentKinds.swift`, behind your module's condition.
3. In that screen, call `shelf.add(_:kind:name:to:)` with bytes or with a file the app made, then close.
4. Give it an `open` screen if a person changes it in place, and save with `shelf.save(_:over:)`. Without one, the system's preview opens the content.
5. If the system cannot draw your file, pass a small PNG as `preview`.

Before implementation, decide what a person would put on a result, how large it can be, and what the app says when the device is full. Test Undo after removing a result with attachments, Erase Everything while a large file is being added, and a file name in another script.

Sources: [Quick Look](https://developer.apple.com/documentation/quicklook) and [reading a folder as a zip](https://developer.apple.com/documentation/foundation/nsfilecoordinator/readingoptions/foruploading), read 2026-12-15. [Encrypting your app's files](https://developer.apple.com/documentation/uikit/encrypting-your-app-s-files), read 2026-12-14.
