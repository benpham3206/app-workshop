---
name: apple-feature
description: Add a SwiftUI feature that shares permissions, audio, media, purchases, haptics, or stored data with existing features.
---

# Apple feature

Use this when a SwiftUI feature touches behavior the app already owns. Use `write-swift` for a Swift language or concurrency question by itself. Start by tracing the new action from its button to the existing owner of every resource it touches.

- For prompts, denied access, sensor lifecycle, or approximate location, read [Permissions and sensors](references/permissions-and-sensors.md).
- For recording, playback, metering, audio routes, or a client changing the shared audio session, read [Audio](references/audio.md).
- For importing, scanning, sharing, or removing location metadata from pictures and video, read [Pictures and video](references/pictures-and-video.md).
- For StoreKit, offline access, or purchases arriving during a refresh, read [Purchases](references/purchases.md).
- For system feedback, custom patterns, or one app-wide strength setting, read [Haptics](references/haptics.md).
- For anything the app keeps, read [Stored data](references/stored-data.md) before adding the first write.
- For type-checks and Mac unit tests with no simulator or test window, read [Mac checks](references/mac-checks.md).

Route shared actions through the existing owner. Check a pair of features together, such as an active recording while the user enables the level meter. A feature test in isolation can miss a change to the neighbor's state.

For a compile-time switch, guard every owned Swift file and test with the feature's outer `#if` from first line to last. Nest the platform condition inside it. Build with the feature on, off, and beside the features it shares state with. Check the catalog, settings, strings, and every affected data-store switch for missing wiring.

Finish with the outcomes for both features, the target checks that ran, and any runtime behavior still to prove. Leave space for `references/notifications.md` and `references/widgets-and-live-activities.md` when those features have evidence.
