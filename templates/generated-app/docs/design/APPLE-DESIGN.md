<!-- Rendered from core/principles/apple-design.json by `make design-guide`. Edit the JSON. -->

# Apple's design principles in this app

What the starter already does for each of [Apple's eight principles](https://developer.apple.com/design/human-interface-guidelines/design-principles), and what checks it. Keep each one true as the app grows. `make check` and the gates are in `docs/quality/`.

## Purpose

Apple asks: Create value; Keep focused; Find new ways to solve the problem.

The brief names the person, the one job, and what is left out before any screen is built. The starter has one task and one list.

Checked by: gate `product-brief`

## Agency

Apple asks: Stay out of the way; Give people the freedom to explore; Help people recover from mistakes.

The app opens on its content with no sign-in or tour. Running work can be stopped from its row, a deleted result comes back with Undo, and every change is saved as it happens.

Checked by: `templates/starters/apple/AppTests/FirstTaskTests.swift`

## Responsibility

Apple asks: Be fully transparent about what your product does and why; Keep people's information safe.

A sensor is off until product.json names it with a reason. The reason is the permission prompt's text and the switch's caption. Collected data is declared once and checked against the privacy manifest.

Checked by: `make check`, gate `privacy`, gate `data-safety`

## Familiarity

Apple asks: Use concepts that people know; Keep visuals and interactions consistent; Provide clear feedback.

System navigation, toolbars, lists, forms, alerts, and SF Symbols only. A working row holds the place where the result arrives, and a failure says what happened with a way to try again.

Checked by: gate `native-review`

## Flexibility

Apple asks: Design for everyone; Preserve a person's context; Consider a variety of input methods; Approach every platform with intention.

Layout comes from size classes and the space a view has, never a device name, so one app fits iPhone, iPhone Duo in every pose, iPad windows, Mac, and Watch. State lives outside views and survives a resize. Each platform has its own root view.

Checked by: `make check`, gate `iphone-duo-poses`, gate `device-journey`

## Simplicity

Apple asks: Include just what's necessary; Be concise; Establish hierarchy.

One list, one detail, one action, each named with the fewest words. The most common action is the only prominent control.

Checked by: gate `first-flow`

## Craft

Apple asks: Quality sets the tone; Experiment and iterate; Maintain your craft.

A native review on real devices before release, with evidence for each gate. Contract sources carry the date they were last checked against Apple's pages.

Checked by: gate `native-review`, gate `device-journey`

## Delight

Apple asks: Identify the emotion you want to inspire; Create defining moments; Don't mistake delight for decoration; Consider the whole.

The identity contract names the feeling before any screen is styled. The starter marks a result with one haptic. The `badges` and `mascot` modules add an award for a result and a character for the empty moments; delight beyond that is the product's to add on top of the other seven.

Checked by: A person judges it.

Gap: No check: a person judges it at the native review.

## Foundations

| Foundation | What the starter does | Checked by | Gap |
| --- | --- | --- | --- |
| [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) | System controls and text styles, so Dynamic Type, VoiceOver, increased contrast, and reduced motion work without code. Toolbar items carry a title with their symbol. | gate `device-journey` |  |
| [App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons) | A placeholder icon of two layers of glass on the product's accent, built for every appearance. `make icon-preview` renders each one, and `make release-check` lists the icon until it is replaced. | `tests/generation/test_scaffold.py` | The placeholder is not a design. A release needs the product's own icon. |
| [Branding](https://developer.apple.com/design/human-interface-guidelines/branding) | One identity contract and the product's own accent color from product.json; everything else stays the system's. | A person judges it. |  |
| [Color](https://developer.apple.com/design/human-interface-guidelines/color) | System colors plus one accent with a light and a dark value, written into the asset catalog from product.json. | A person judges it. |  |
| [Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode) | Semantic colors and materials only, so both appearances work. The accent has a dark value. | gate `native-review` |  |
| [Icons](https://developer.apple.com/design/human-interface-guidelines/icons) | SF Symbols for every interface icon, always with a title. | A person judges it. |  |
| [Images](https://developer.apple.com/design/human-interface-guidelines/images) | Artwork goes in asset catalogs at every scale. | A person judges it. | The starter ships no artwork beyond the placeholder icon and the placeholder mascot. |
| [Inclusion](https://developer.apple.com/design/human-interface-guidelines/inclusion) | The brief names who the product is for and who it leaves out, in plain words. | A person judges it. | No check: a person reads the copy. |
| [Layout](https://developer.apple.com/design/human-interface-guidelines/layout) | System navigation containers and size classes; bars stand on the side on iPhone Duo; no fixed device sizes. | `make check`, gate `iphone-duo-poses` |  |
| [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) | System bars and sheets bring their own material. Custom glass is used only where the rules allow. | gate `native-review` |  |
| [Motion](https://developer.apple.com/design/human-interface-guidelines/motion) | System transitions; a change of list content animates; the mascot's mood changes in one short move; nothing loops. | A person judges it. |  |
| [Privacy](https://developer.apple.com/design/human-interface-guidelines/privacy) | Purpose strings, required-reason APIs, and collected data are checked against code and the privacy manifest. A permission is asked for only when the person turns its sensor on. | `make check`, gate `privacy` |  |
| [Right to left](https://developer.apple.com/design/human-interface-guidelines/right-to-left) | Leading and trailing alignment and system containers, so the layout mirrors. | A person judges it. | No right-to-left run is recorded yet. |
| [SF Symbols](https://developer.apple.com/design/human-interface-guidelines/sf-symbols) | Every symbol the starter shows is an SF Symbol named in code or in the sensor catalog. | A person judges it. |  |
| [Typography](https://developer.apple.com/design/human-interface-guidelines/typography) | Text styles only, so type follows the person's size setting on every platform. | gate `device-journey` |  |
| [Writing](https://developer.apple.com/design/human-interface-guidelines/writing) | Labels say what happens in the fewest words. An empty state says what is missing and the action that fixes it. | gate `native-review` |  |
