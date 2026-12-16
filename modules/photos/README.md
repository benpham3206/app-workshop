# Photos module

Use when a person wants to keep a picture or a video with a result: how a repair looked before, the label on a bottle, a short clip of a sound the car makes.

It needs the `attachments` module and adds to its Add menu. A picture or a video is an attachment like any other, so Undo, Erase Everything, Export Your Data, Share, and Remove already work for it.

## What the starter gives you

- Add, then Photo Library opens the system's own picker. It takes several pictures and videos at once, and the app is not asked for permission, because the picker runs outside the app and shows the app only what the person picks.
- Add, then Take Photo opens the system's camera screen on iPhone and iPad. The permission is asked the first time a person chooses it, with the reason from `product.json`, and not before. After a no, the screen says how to allow the camera in Settings, and the library still works.
- Add, then Record Video opens the same screen set to video, when the product names the microphone too. The microphone is asked when Record Video is chosen. A person who says no to it can still record, without sound.
- Several picks arrive in the order the person picked them. If one of them cannot be read, the others are still kept, and the app says how many were not added.
- A video comes as a file and is moved into the app, never read into memory. When loading takes longer than 300 ms, the section shows a progress row with a Stop button.
- Pictures and videos from another app can be dropped on the result's attachments, or pasted with Paste in the Add menu. This works for every kind of attachment, not only these.
- A picture or a video kept by the app has no place in it. See the first decision below.

On a Mac the Add menu offers Photo Library only. The camera kinds are left out there.

## Decisions the starter made, and where to change them

**The place a picture or a video was taken.** Both can carry the place and the camera's details. Apple's share sheet in Photos sends the place along unless the person turns Location off under Options, and the same holds for any file that leaves the app. The app has more ways out than a share sheet: Quick Look's own Share button, a drag, and the zip from Export Your Data, which holds each attachment as the file it is. The app cannot stop all of them, so the copy it keeps has the place taken out, and the person's own library still has the original. Only a file that has a place is rewritten, without re-encoding where the system allows it, and the date and the rest of what the picture says stay. A file whose place cannot be removed is not kept, and counts as not added. To keep the place, for a product that shows where a picture was taken, set `PhotoLocation.keeps` to `true` in `App/PhotoLocation.swift`, and say so in the privacy policy.

**How large a picture or a video is kept.** The app keeps what the picker gives: `preferredItemEncoding` is `.current`, so a HEIC stays a HEIC and nothing is converted. The app does not make a picture smaller. Apple says HEIF and HEVC take less space than JPEG and H.264, and gives no figure, so the size of a HEIC, or of a Live Photo with its moving half, is not confirmed here. Measure a few on a device before you promise a number. A Live Photo is kept as its still picture; its moving half is not kept. This is how the picker is set up, and it is not confirmed on a device. A video is kept as it is, with no limit set by the app, and a recording made in the app stops at ten minutes (`videoMaximumDuration`). When the device is full, the app says "That Could Not Be Added" and "If this device is full, make some room and try again." A file the system hands over as its own temporary copy is moved, so it takes no second room. A file that is the person's own, such as one dropped from the Files app, is copied, so the device needs room for it once more.

**Which camera screen.** SwiftUI has no camera view in the iOS 27.3 SDK, only an accessory a scene can show, so the app wraps the system's `UIImagePickerController` with the camera as its source. Apple has not marked that source deprecated, though the photo library sources of the same class are. A camera screen of your own with AVFoundation is the other way. It gives more control, and costs a preview, a shutter, rotation, and focus to build and test on a device.

**The camera and microphone switches.** The `camera` and `microphone` sensors in `Shared/Sensors/` already hold the purpose string and a switch in the app's settings. Choosing Take Photo turns the camera switch on and asks the system once. A person who turned the switch off in Settings and chooses Take Photo again turns it on again, because the choice is a yes. Nothing asks at launch or when the Add menu opens.

## What you must do

- Name the sensors in `product.json`. A module's contract has no field that says it needs a sensor, so the starter checks at run time: **Take Photo appears only when `camera` is named, and Record Video only when `microphone` is named too.** A product with no sensors builds with a warning that says so, and offers the library alone. Write the reason of each sensor in the person's words.
- Decide whether videos are offered, and how long a recording may be. Take `.videos` out of `PhotoLibrary.filter` to offer pictures only, and change `videoMaximumDuration` in `App/PhotoCamera.swift`.
- Decide whether a picture, a video, or a scan leaves the device. If it does, add its data type under `data` in `product.json`.
- Test with VoiceOver, the largest text size, a video of several minutes, a pick of twenty pictures with one that cannot load, a full device, and a person who says no to the camera and then yes in Settings. None of this was run on a device when the module was written.

## Where the code is

| File | Job |
| --- | --- |
| `App/PhotoLibrary.swift` | The picker, and how a pick becomes a file |
| `App/PhotoCamera.swift` | The camera screen, iPhone and iPad |
| `App/PhotoLocation.swift` | Takes the place out of a picture or a video |
| `App/AttachmentIntake.swift` | Names, the order of several picks, a failure among them, moving a file instead of reading it |
| `App/AttachmentCamera.swift` | When the camera is asked for |
| `App/AttachmentIntakeViews.swift` | The progress row, drop and paste, the notice for a camera that cannot open |

The last three belong to the `attachments` module, because drop and paste work for every kind.

Sources, read 2026-12-15: [Photos picker in SwiftUI](https://developer.apple.com/documentation/photokit/photospicker), [Embed the Photos picker in your app](https://developer.apple.com/videos/play/wwdc2023/10107/), [Manage location metadata in Photos](https://support.apple.com/guide/personal-safety/manage-location-metadata-in-photos-ips0d7a5df82/web), [HEIF and HEVC media on Apple devices](https://support.apple.com/en-us/116944), and the iPhoneOS 27.3 and MacOSX 27.3 SDK interfaces for `PhotosUI`, `AVFoundation`, `ImageIO`, and `UIKit`.
