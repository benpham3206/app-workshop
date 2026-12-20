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

## Draw it in Sketch

This section tells you how to name what you draw in Sketch so the factory can read it into `product.json`. Draw on Apple's iOS 27 or macOS 27 UI kit and save the document. From the app-workshop checkout, run:

```sh
make sketch-read SKETCH=path/to/Look.sketch PROJECT=path/to/app
```

The reader opens the saved file as the ZIP archive of JSON files that it is, so Sketch need not be running. Then run the `make update` command it prints.

| What you draw | The Sketch object and its name | Where it goes |
| --- | --- | --- |
| The page | Swatch `Backgrounds/Light/Primary` and `Backgrounds/Dark/Primary`, or the kit's `Backgrounds/Dark - Base/Primary` | `tokens.light.page`, `tokens.dark.page` |
| A raised surface | Swatch `Backgrounds/<Appearance>/Secondary` | `tokens.<appearance>.surface` |
| Dividers | Swatch `Separators/<Appearance>/Opaque` | `tokens.<appearance>.line` |
| Text | Swatch `Labels/<Appearance>/1 Primary` | `tokens.<appearance>.text` |
| Quiet text | Swatch `Labels/<Appearance>/2 Secondary` | `tokens.<appearance>.quiet` |
| The accent | Swatch `Accent/Light` and `Accent/Dark`. The kit has no accent swatch, so add one | `tokens.<appearance>.accent` |
| Increase Contrast | The same names with `Light - Increase Contrast` or `Dark - Increase Contrast` as the appearance | `sketch.contrast` |
| Type | Every text style, such as the kit's `06 Body/1 Default` | `sketch.type`, with each style's font, size, line height, and system design |
| The icon | A frame named `App Icon` | Checked and reported. Nothing is written |

`<Appearance>` is `Light` or `Dark`. The swatch names follow the kit's own, read through Sketch's MCP server on 2026-12-14.

What the reader does with them:

- It writes `tokens` only when both palettes have all six roles. A role that the document lacks and that `tokens` already holds is kept. Otherwise the reader writes no tokens and names each missing swatch.
- A swatch with alpha below 1 is blended over the page of its appearance, and the report gives the result. The kit's `Labels/Light/2 Secondary` is `#3C3C43` at alpha 0.6, which blends over white to `#8A8A8E`. That reads 3.4:1 on white, below the 4.5:1 floor for quiet text, so the reader refuses it. Draw an opaque quiet color instead.
- It refuses the whole palette when one pair falls below the contrast floor in "Contrast checks" below, names both colors and the ratio, and writes nothing.
- It reports a font the system does not ship. An app shows such a font only when it bundles a licensed copy. Apple says, "If SwiftUI can't retrieve and apply your font, it renders the text view with the default system font instead." ([Applying custom fonts to text](https://developer.apple.com/documentation/swiftui/applying-custom-fonts-to-text), read 2026-12-14.)
- It reads nothing from a document whose color profile is Display P3, because `tokens` holds sRGB hex colors. Change the document's color profile to sRGB and save it.
- A second read of the same document changes nothing.

The app takes the accent from `tokens`, and the site takes all six roles. Nothing reads `sketch.type` or `sketch.contrast` yet. The type step still takes its system design from the chosen direction.

For the icon, Apple asks for layers drawn on a 1024 by 1024 canvas for iPhone, iPad, and Mac, or 1088 by 1088 for Apple Watch, numbered from back to front, with text converted to outlines and no shadows, blurs, or background color. Export each layer as SVG, or PNG where SVG cannot hold it, without the canvas mask, and drag the files into Icon Composer ([Creating your app icon using Icon Composer](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer), read 2026-12-14). The reader checks the `App Icon` frame for those points. It cannot export the layers, because drawing a layer as SVG needs Sketch. Icon Composer stays the last step, as in "Choose an icon" above.

## Contrast checks

Use 4.5:1 for ordinary text up to 17 points, including links and borderless buttons. Use 3:1 for symbols and large or bold labels. The filled-button row measures the higher-contrast black or white label against the accent fill at the 4.5:1 text floor. Apple allows a default appearance with lower contrast when Increase Contrast provides a higher-contrast scheme. The factory allows a hand-written default accent at 3:1 or higher when Increase Contrast improves it. The Increase Contrast appearance still needs 4.5:1 for ordinary text.

The palette keeps a derived accent that already reaches 4.5:1. If it needs to move, the tool changes lightness and keeps the original hue and as much chroma as sRGB can show. A gray accent uses plain grays when the neutral family is `accent`.

`make check` reports exact threshold failures and gives a note when an Increase Contrast pair meets its minimum but falls short of Apple's 7:1 target for custom colors. Check native controls on a device in each appearance. Native controls use system backgrounds and may choose a different filled-button label than the palette's reference label.

Sources checked 2026-12-13. [Apple Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), [Apple Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode), and [WCAG non-text contrast](https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast.html).

## What to check on a device

The system draws navigation titles in its default design. The preview uses system type even when you name a custom face. Review status bars, haptics, motion, and sound on the device where the app will run.

## Change the starter's expression

Set `identity` to a name of your own or use one of the examples in `design/identity/`. An example supplies defaults. In `product.json`, give your product its own `tokens` and run `make update` to apply the new values to factory-owned files.

| Token | What it changes |
| --- | --- |
| `light`, `dark` | The six semantic colors in each appearance. Supply both palettes. The compiler derives the Increase Contrast colors. Generated checks measure the existing contrast floors. |
| `spacing`, `radius` | Points between content and the corner radius of custom surfaces. The button retains a 44-point minimum target. |
| `button` | `native`, `filled`, or `outline` for primary actions. Fill needs a palette. System toolbar, row, and dialog controls keep their platform roles. |
| `type_design`, `type_scale`, `face` | The system font design, size as a percentage, and optional PostScript name of a custom face. Bundle and register your licensed font in the app target first. The starter scales the face with Dynamic Type. |
| `motion` | `gentle`, `spring`, `quick`, or `none` for phase transitions. Reduce Motion turns them off. |
| `material` | A recipe from the workshop’s `design/materials/` folder, `none`, or an array of layers. The top-level material field still works. |
| `haptics` | `system`, `custom`, or `off` for starter feedback. The person's strength setting still applies where the haptics module is present. |
| `layout` | `split` keeps the adaptive results and detail columns. `sidebar` opens the compact iPhone side menu. `tabs` gives settings a tab. `canvas` leads with the primary action, and `feed` leads with results. Watch keeps its own compact navigation. |
| `rows` | How one result is set in the list and at the top of its page. `card` is a filled surface with the title over its time. `ruled` puts the date first, between hairlines, as a journal does. `ledger` gives the time its own column, as a log does. `tile` sets results side by side under a heavy rule, as a front page does. An identity picks one, and you can pick another. |
| `loading` | The indeterminate progress indicator. Use `system` for the default, or choose `default`, `arcs`, `rotatingDots`, `flickeringDots`, `scalingDots`, `opacityDots`, `equalizer`, `growingArc`, `growingCircle`, or `gradient` to include ActivityIndicatorView. Reduce Motion uses the system indicator. |

Extra keys stay in the generated `product.json` for the builder to use. The style check only scans the workshop's own starter. The workshop’s `design/range/` gallery includes full product specs. Apple’s [custom font guide](https://developer.apple.com/documentation/swiftui/applying-custom-fonts-to-text) covers bundling and Dynamic Type, checked December 17, 2026.
