# Scans module

Use when a person wants to keep a paper document with a result: a receipt, a warranty card, a letter from the landlord. They hold the phone over the page, and the app keeps one PDF whose text a search can find and a person can copy.

It needs the `attachments` module and adds Scan Document to its Add menu. A scan is an attachment like any other, so Undo, Erase Everything, Export Your Data, Share, and Remove already work for it. It is for iPhone and iPad. A Mac has no document camera, and the Add menu leaves Scan Document out there.

## What the starter gives you

- Add, then Scan Document opens the system's document camera. It finds the edges of the page, takes the picture when the page is steady, and takes several pages in a row.
- The permission is asked the first time a person chooses Scan Document, with the reason from `product.json`, and not before. After a no, the screen says how to allow the camera in Settings, and the rest of the app works.
- The app reads the text of each page on the device with Vision, and shows "Page 2 of 3" while it works. Nothing leaves the device.
- One PDF is kept, named for the day and time of the scan, such as "Scan 2026-12-15 14.30.05.pdf". Each page is its picture with the text laid invisibly over it, where it was on the page. A search in the system's preview finds a word, and a person can select and copy it.
- A person can stop the reading and choose Save Without Text. The pages are kept as pictures in the PDF.
- If saving fails, for example when the device is full, the screen says so and offers Try Again, and the pages are not lost until the person closes it.

## Decisions the starter made, and where to change them

**How large a page is kept.** A page is as large as an A4 page, 842 points on its long side, and keeps the shape of the picture. The picture inside keeps all the pixels the camera gave, as a JPEG at quality 0.8. The size of a page in bytes depends on the paper and was not measured on a real scan, so measure a few before you promise a number. Change the quality and the page size in `App/ScanPDF.swift`.

**The language of the text.** Vision chooses the language of a page itself, with correction on, at its accurate level. Name the languages of your product in `VisionTextReader` if it only meets one or two, which makes the reading faster and the result better. Vision's own list of supported languages differs by system version, so read the list on a device before you promise a language.

**The camera.** Scan Document needs the `camera` sensor. A module's contract has no field that says it needs a sensor, so the starter checks at run time: **Scan Document appears only when `product.json` names the `camera` sensor.** A product with no sensors builds with a warning that says so. The contract also lists `NSCameraUsageDescription` with a detection rule, so the readiness check says when the document camera is in the code and the purpose string is not set. Apple does not say on the page for the document camera that it needs the camera purpose string. It is the same camera, and the starter treats it as needed. This is not confirmed on Apple's page.

**The switch.** The `camera` sensor has a switch in the app's settings. Choosing Scan Document turns it on and asks the system once. If the person turned it off in Settings, choosing Scan Document turns it on again, because the choice is a yes.

## What you must do

- Name the `camera` sensor in `product.json`, with the reason in the person's words.
- Decide the page size and quality, the languages, and whether a scan is read for text at all.
- Decide whether a scan leaves the device. If it does, add its data type under `data` in `product.json`. A scan of a receipt holds names, addresses, and numbers.
- Test with a page of small print, a page held at an angle, twenty pages, a full device, VoiceOver, and the largest text size. None of this was run on a device when the module was written, and the document camera cannot run in the simulator.

## Where the code is

| File | Job |
| --- | --- |
| `App/ScanDocument.swift` | The screen, its phases, and the document camera |
| `App/ScanPDF.swift` | Reading the text of a page and making the PDF |
| `App/AttachmentCamera.swift` | When the camera is asked for (in `attachments`) |
| `App/AttachmentIntakeViews.swift` | The notice for a camera that cannot open (in `attachments`) |

Sources, read 2026-12-15: [VNDocumentCameraViewController](https://developer.apple.com/documentation/visionkit/vndocumentcameraviewcontroller) and [RecognizeTextRequest](https://developer.apple.com/documentation/vision/recognizetextrequest), as the iPhoneOS 27.3 SDK interfaces say.
