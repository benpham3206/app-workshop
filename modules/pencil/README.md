# Pencil module

Use when a person wants to sketch on a result: the shape of a part, a floor plan, how a joint went together. A drawing is one more attachment on the result, so it follows the same Undo, export, and erase rules, and the results list looks the same without it.

Select `attachments` and `pencil` together. This module adds one kind to the Attachments section and nothing else.

## What the starter gives you

On iPhone and iPad, Add → Drawing opens a canvas that fills the window. The person draws with Apple Pencil or a finger and picks pens from Apple's tool picker.

- The drawing saves a second after the first change not yet written, and at once when the app leaves the screen or the canvas closes. Closing the canvas, a call, or the app being ended loses at most the last second.
- A drawing nobody drew on is not kept. The first stroke makes it.
- The name sits at the top. It takes typing, and handwriting with Scribble. Done closes the canvas (Command-Return on a keyboard); Escape closes it too.
- Undo and Redo in the canvas are its own. They never undo the list behind it.
- A finger draws unless the person chose Apple Pencil only in Settings. The starter has no setting of its own for this.
- The canvas scrolls and zooms. A drawing made on a larger screen opens with every stroke in view on a smaller one.
- VoiceOver reads the canvas as the drawing's name followed by "drawing canvas", with a hint.
- A drawing made with pens this device does not know opens to look at and is never saved over. A file this device cannot read at all shows a message and stays as it is.
- The list shows a small picture of each drawing, one for a light screen and one for a dark one.

On a Mac, PencilKit can read a drawing but cannot draw, so Add leaves Drawing out. A drawing made on an iPhone or iPad opens in a window that scrolls, prints with Print (Command-P), and closes with Done. Drawings do not reach the person's other devices in this version, because attachments do not.

## How it keeps them

A drawing is a PencilKit `PKDrawing`, saved as its own data in a file ending `.drawing`. That is Apple's drawing format, so another app that reads it can read the file in an export. Beside it, `preview.png` and `preview-dark.png` are written when the person leaves the canvas.

The rules that decide when to write and when a drawing may be edited are plain Swift in `App/DrawingRules.swift`, and run on a Mac in `tests/pencil`. The rest is the canvas, which needs a device.

## PencilKit or PaperKit

This module uses PencilKit. A drawing is a single, documented format that a Mac can read and test without a screen, the rules a person feels (newer pens, drawing policy) are all stated in PencilKit's own terms, and it comes to under eight hundred lines of app code.

Pick PaperKit instead when a page mixes drawing with shapes, text, and pictures, or when a Mac has to draw: PaperKit's `PaperMarkupViewController` runs on macOS 26 and later, and PencilKit's canvas does not. Its data is a `PaperMarkup` that only PaperKit reads, its calls are `async`, and it was not tried here. Choosing it means a new module, not a setting.

## iPhone Duo

The App Workshop adaptive layout contract applies: nothing here names the device, and the canvas follows the window it has. Apple says iPhone Duo supports Apple Pencil with USB-C, so notes, sketches, and mark-up work on either display, and that hover is not supported with that pencil on iPhone Duo. The double tap, squeeze, barrel roll, and haptics are features of Apple Pencil Pro, which Apple does not list for iPhone Duo. A product should not depend on any of them. The canvas does not use them itself; the tool picker handles them where a pencil has them.

Closing a Duo while drawing keeps the drawing and its place: the canvas is the same view in a window of another size, and the next write is not tied to the screen. Not confirmed on a device, see below.

## Not confirmed

None of this ran on a device. Each item says what to try.

- Pencil, hover, double tap, and squeeze on an iPad with a Pencil Pro. Choose a double-tap action in Settings and try it with the canvas in front.
- Pencil on an iPhone Duo, with and without hover. Draw, close the Duo, open it, and see whether the stroke, the zoom, and the scroll place are where they were.
- Scribble: write a name with a Pencil in the name field above the canvas, then draw below it. The name field should take the handwriting and the canvas should not.
- Undo in the canvas against the list behind it, with a keyboard (Command-Z) and with the three-finger tap.
- Escape and Command-Return on an iPad with a keyboard, with the tool picker showing.
- A drawing made on a large iPad opened on an iPhone, and one made at a small size opened large.
- VoiceOver on the canvas at the largest text size and in a right-to-left language.
- What an older system does with newer pens. A system may fail to read the data, or read it and report a higher content version. This module handles both, but only the second is tried here.
- A file of zeros reads as an empty drawing, with no error, on a Mac. A damaged file may show as empty rather than unreadable.
- The Mac print dialog and the page it makes of a large drawing.

## Decisions for the builder

Before implementation, decide what a person draws on a result and how large a drawing can get, since PencilKit gives no limit and a long session is a large file.

- Raise `DrawingRules.newestKnownVersion` after each Xcode update, once the app has been tried with the new pens. Until then a drawing made with them opens to look at, and no test reminds you; `PKContentVersion.latest` names the newest one in the SDK.
- Whether the pen the person chose last comes back at the next launch. The tool picker can remember it, but then Erase Everything has to clear that too, so this module turns the memory off. Each opening starts with the system's default pen.
- Whether a drawing is meant to be seen on a Mac only, or drawn there too. The second is PaperKit's job.
- What a person sees when the device is full. The module says so and writes again at the next change.

Sources, read 2026-12-15: [PencilKit](https://developer.apple.com/documentation/pencilkit), [Apple Pencil](https://www.apple.com/apple-pencil/), [Apple unveils iPhone Duo](https://www.apple.com/newsroom/2026/09/apple-unveils-iphone-duo/), [Human Interface Guidelines: Apple Pencil and Scribble](https://developer.apple.com/design/human-interface-guidelines/apple-pencil-and-scribble). The macOS limit comes from the installed SDK (Xcode 27.3), where the canvas and tool picker headers are iOS only. A report that iOS 27.2 shipped Pencil support for iPhone Duo comes from MacRumors, not from Apple.
