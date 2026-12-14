# Type

An app's type comes from the system font in one of four designs. The chosen design direction picks the design, or the identity recipe does until a direction is chosen, and `Shared/Typography.swift` applies it to the app, the watch app, the widgets, and the Lock Screen Live Activity.

| Design | Apple face | Good for |
| --- | --- | --- |
| `default` | SF Pro, SF Compact on Apple Watch | Most apps. Tuned for every size and weight. |
| `rounded` | SF Pro Rounded | Friendly, playful products. Numbers stay easy to read. |
| `serif` | New York | Reading and writing apps. |
| `monospaced` | SF Mono | Code, terminals, and tables of figures. |

Each design keeps Dynamic Type, Bold Text, every weight, optical sizes, and the system's tracking and line-height tables. A text style such as `.body` or `.headline` still sets the size.

## Change the design

Choose a direction in the design step (`docs/design/DESIGN-STEP.md`): its `type` sets the design and, for the default design, the width, and the update writes both into `Shared/Typography.swift`. Without a chosen direction the design comes from the identity's `type_design` in its `contract.json` in app-workshop. You can also edit `Typography.design` by hand; the update then leaves the file alone.

To use a second design for one element, such as figures in a timer, set it on that view:

```swift
Text(remaining, format: .number).fontDesign(.monospaced).monospacedDigit()
```

## Apple's font files

Apple offers SF Pro, SF Compact, SF Mono, and New York for download at [developer.apple.com/fonts](https://developer.apple.com/fonts/). Their license allows the files only for mock-ups and says "You may not embed the Apple Font in any software programs." An app never bundles them. It uses the same faces through the system font, which needs no file and no license.

Use the downloads for design work: install them, then pick them in Sketch, Figma, Keynote, or Font Book to match what the app will show.

## A licensed custom font

Use a custom font only when the brand needs a face the system does not have, and only with a license that allows embedding in an app.

1. Add the `.otf` or `.ttf` file to `App/` and list it under `UIAppFonts` (iPhone, iPad, watch) or `ATSApplicationFontsPath` (Mac) in the target's Info.plist.
2. Create it with a text style, so it follows Dynamic Type:

   ```swift
   Font.custom("Brand-Regular", size: 17, relativeTo: .body)
   ```

3. Check it at the largest accessibility size, in Bold Text, and in every language the app ships.
4. Record the license file under `design/assets/` with the font's source.

Sources checked 2026-12-13: [Apple fonts](https://developer.apple.com/fonts/) and its license, [Font.Design](https://developer.apple.com/documentation/swiftui/font/design), [Font.custom(_:size:relativeTo:)](https://developer.apple.com/documentation/swiftui/font/custom(_:size:relativeto:)), [Typography HIG](https://developer.apple.com/design/human-interface-guidelines/typography).
