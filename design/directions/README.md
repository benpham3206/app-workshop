# The design step

This step turns what you want the product to be into its type, its colors, and its icon, and lets you choose by looking at the running app. You write the philosophy. A model or a person writes a few directions from it. You pick one.

## 1. Write the philosophy

Add `philosophy` to `product.json`, in your own words:

```json
"philosophy": {
  "experience": "It is three in the afternoon and your back has been in a chair for five hours. One minute later you are standing, breathing slower, and the afternoon feels possible again.",
  "feel": ["calm", "warm", "unhurried"],
  "never": ["a gym app", "streak guilt", "neon"],
  "like": ["a paper notebook", "morning light"],
  "ambitions": ["The room dims and the phone becomes a breathing light"]
}
```

- `experience` describes what a person experiences when the product works. A short scene can be enough.
- `feel` names the feelings the product should leave with the person.
- `never` names what to avoid.
- `like` names things from the world that the experience resembles.
- `ambitions` records what else the product could become.

Include `experience` and `feel`. The other fields are optional.

## 2. Get directions

Run `make design-brief` to print the philosophy and the fields to fill in. You or a model can write one or more directions in `design/directions.json`. Three or four distinct ideas give you a choice. Keep names short and explain each choice in a sentence when you can.

| Field | What to write | What the factory uses |
| --- | --- | --- |
| `type` | A system `design` of `default`, `rounded`, `serif`, or `monospaced`. The default design can also take a `width`. An optional `face` records the custom typeface you intend to license and install. | The preview and generated SwiftUI starter use the system design and width. |
| `color` | A hex accent and a neutral family of `plain`, `warm`, `cool`, or `accent`. | The app takes the accent in four appearances. The site takes the six palette roles. |
| `icon` | An optional idea and the motifs it is drawn from. | The icon brief adds the idea to the product promise, effective accent, and feel. |
| `beyond` | The builder's other ideas. Give each an `idea`, `answers`, and `why`. Add any other fields you need. | The direction record keeps the whole item for the builder. |

Each choice has `answers` and `why`. Quote at least three characters from the philosophy on word boundaries or use a reference such as `experience`, `feel[0]`, `never[1]`, `like[2]`, or `ambitions[0]`. List indexes start at zero. Use at least three words in `why` to describe the connection. For a `never` line, say what the choice avoids.

## 3. Look and choose

Run `make design` to build `docs/design/board/index.html`. The app's tests draw light and dark, both with Increase Contrast, the largest text size, and a list with sample results. The board shows the effective palette, the contrast ratios, and the philosophy behind each choice. Hand-written `tokens` take precedence over every derived palette.

A screenshot run must write every expected image before it replaces the previous board. The test checks whether UIKit drew the complete view. If drawing fails, the tool keeps the previous board and prints the command to make a board without screenshots. Checked 2026-12-13. [UIKit screenshot result](https://developer.apple.com/documentation/uikit/uiview/drawhierarchy(in:afterscreenupdates:)).

Run `make design-choose DIRECTION=<id>` with the direction id. The tool replaces `product.json` with the complete new file. Use the printed `make update` command in the app-workshop checkout. The update records the selection in `docs/design/DIRECTION.md` and applies the system type and the effective colors.

## 4. Choose an icon

Run `make icon-plan` when the brief has a product promise and motifs. Put each candidate's Icon Composer package in its own folder under `design/icons/`. For example, use `design/icons/Blue Sky/AppIcon.icon` with an `icon.json` inside the package. Use real folders and files throughout the icon options. The tool refuses symbolic links before it previews or copies an icon. If Icon Composer is available, the board renders six appearances and a 32-point view.

Run `make icon-choose 'ICON=Blue Sky'` to copy the candidate into `Shared/AppIcon.icon`. The tool keeps the previous icon if installation fails. Once you edit or replace the package, the factory leaves all of it to you on future updates. Run `make icon-preview` to review it in each appearance. The app's `docs/design/APP-ICON.md` covers Icon Composer.

## Contrast checks

Use 4.5:1 for ordinary text up to 17 points, including links and borderless buttons. Use 3:1 for symbols and large or bold labels. The filled-button row measures the higher-contrast black or white label against the accent fill at the 4.5:1 text floor. Apple allows a default appearance with lower contrast when Increase Contrast provides a higher-contrast scheme. The factory allows a hand-written default accent at 3:1 or higher when Increase Contrast improves it. The Increase Contrast appearance still needs 4.5:1 for ordinary text.

The palette keeps a derived accent that already reaches 4.5:1. If it needs to move, the tool changes lightness and keeps the original hue and as much chroma as sRGB can show. A gray accent uses plain grays when the neutral family is `accent`.

`make check` reports exact threshold failures and gives a note when an Increase Contrast pair meets its minimum but falls short of Apple's 7:1 target for custom colors. Check native controls on a device in each appearance. Native controls use system backgrounds and may choose a different filled-button label than the palette's reference label.

Sources checked 2026-12-13. [Apple Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), [Apple Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode), and [WCAG non-text contrast](https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast.html).

## What to check on a device

The system draws navigation titles in its default design. The preview uses system type even when you name a custom face. Review status bars, haptics, motion, and sound on the device where the app will run.
