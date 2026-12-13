<!-- Rendered from core/principles/apple-design.json by `make design-guide`. Edit the JSON. -->

# Apple's design principles in both boilerplates

Eight principles and the Human Interface Guidelines foundations, last read on 2026-12-12 from [Apple's page](https://developer.apple.com/design/human-interface-guidelines/design-principles). App paths are in app-workshop. Site paths are in web-workshop.

## Principles

### Purpose

Apple asks: Create value; Keep focused; Find new ways to solve the problem.

- **App:** The brief names the person, the one job, and what is left out before any screen is built. The starter has one task and one list.
  - Open first: `templates/generated-app/docs/product/BRIEF.md`
  - Checked by: gate `product-brief`
- **Site:** The home page says the product's name, its one line, and its status, from product.json. Nothing else sits above them.
  - Open first: `src/pages/index.astro`
  - Checked by: `tests/site.test.mjs`

### Agency

Apple asks: Stay out of the way; Give people the freedom to explore; Help people recover from mistakes.

- **App:** The app opens on its content with no sign-in or tour. Running work can be stopped from its row, a deleted result comes back with Undo, and every change is saved as it happens.
  - Open first: `templates/starters/apple/Shared/FirstTask.swift`
  - Checked by: `templates/starters/apple/AppTests/FirstTaskTests.swift`
- **Site:** Every page is one link from every other. Nothing covers the page, and sound stays off until the visitor turns it on.
  - Open first: `src/layouts/Site.astro`
  - Checked by: `tests/site.test.mjs`

### Responsibility

Apple asks: Be fully transparent about what your product does and why; Keep people's information safe.

- **App:** A sensor is off until product.json names it with a reason. The reason is the permission prompt's text and the switch's caption. Collected data is declared once and checked against the privacy manifest.
  - Open first: `config/capabilities/sensors.json`
  - Checked by: `make check`, gate `privacy`, gate `data-safety`
- **Site:** The privacy page lists what the app collects and which sensors it reads, from the app's resolved plan. The site sets no cookie and loads nothing from another host.
  - Open first: `src/pages/privacy.astro`
  - Checked by: `tests/site.test.mjs`

### Familiarity

Apple asks: Use concepts that people know; Keep visuals and interactions consistent; Provide clear feedback.

- **App:** System navigation, toolbars, lists, forms, alerts, and SF Symbols only. A working row holds the place where the result arrives, and a failure says what happened with a way to try again.
  - Open first: `templates/starters/apple/App/RootView.swift`
  - Checked by: gate `native-review`
- **Site:** A header with the mark and the places, underlined links, a footer with the legal pages. The current place is marked.
  - Open first: `src/layouts/Site.astro`
  - Checked by: `tests/site.test.mjs`

### Flexibility

Apple asks: Design for everyone; Preserve a person's context; Consider a variety of input methods; Approach every platform with intention.

- **App:** Layout comes from size classes and the space a view has, never a device name, so one app fits iPhone, iPhone Duo in every pose, iPad windows, Mac, and Watch. State lives outside views and survives a resize. Each platform has its own root view.
  - Open first: `config/capabilities/layout-rules.json`
  - Checked by: `make check`, gate `iphone-duo-poses`, gate `device-journey`
- **Site:** Fluid type in rem, one gutter, light and dark, reduced motion, and every page readable with JavaScript off, from a 320 px phone to a desktop.
  - Open first: `src/styles/site.css`
  - Checked by: `tests/site.test.mjs`

### Simplicity

Apple asks: Include just what's necessary; Be concise; Establish hierarchy.

- **App:** One list, one detail, one action, each named with the fewest words. The most common action is the only prominent control.
  - Open first: `templates/starters/apple/Shared/EntryViews.swift`
  - Checked by: gate `first-flow`
- **Site:** The canon fixes six colors, one type scale, and the words a page may not use. Size budgets stop a page from growing unnoticed.
  - Open first: `world.md`
  - Checked by: `tests/canon.test.mjs`, `tests/budgets.test.mjs`

### Craft

Apple asks: Quality sets the tone; Experiment and iterate; Maintain your craft.

- **App:** A native review on real devices before release, with evidence for each gate. Contract sources carry the date they were last checked against Apple's pages.
  - Open first: `design/NATIVE-REVIEW.md`
  - Checked by: gate `native-review`, gate `device-journey`
- **Site:** One verify command: facts, build, size budgets, then every page in a real browser in light and dark.
  - Open first: `tests/budgets.test.mjs`
  - Checked by: `make verify`

### Delight

Apple asks: Identify the emotion you want to inspire; Create defining moments; Don't mistake delight for decoration; Consider the whole.

- **App:** The identity contract names the feeling before any screen is styled. The starter marks a result with one haptic. The `badges` and `mascot` modules add an award for a result and a character for the empty moments; delight beyond that is the product's to add on top of the other seven.
  - Open first: `design/identity/calm-precise/contract.json`
  - Checked by: A person judges it.
  - Gap: No check: a person judges it at the native review.
- **Site:** A site can be a place: the world canvas and the place home, both off unless product.json turns them on. Motion stops under reduced motion.
  - Open first: `src/world/sky.ts`
  - Checked by: `tests/site.test.mjs`
  - Gap: Whether the place is delightful is a person's call.

## Foundations

### [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)

- **App:** System controls and text styles, so Dynamic Type, VoiceOver, increased contrast, and reduced motion work without code. Toolbar items carry a title with their symbol.
  - Open first: `templates/starters/apple/Shared/EntryViews.swift`
  - Checked by: gate `device-journey`
- **Site:** axe runs on every page in light and dark; a skip link, focus rings, and named controls.
  - Open first: `tests/site.test.mjs`
  - Checked by: `tests/site.test.mjs`

### [App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons)

- **App:** A placeholder icon of two layers of glass on the product's accent, built for every appearance. `make icon-preview` renders each one, and `make release-check` lists the icon until it is replaced.
  - Open first: `templates/starters/apple/Shared/AppIcon.icon/icon.json`
  - Checked by: `tests/generation/test_scaffold.py`
  - Gap: The placeholder is not a design. A release needs the product's own icon.
- **Site:** One drawn mark, used in the header and as the favicon.
  - Open first: `src/components/Mark.astro`
  - Checked by: A person judges it.
  - Gap: The example mark is a placeholder.

### [Branding](https://developer.apple.com/design/human-interface-guidelines/branding)

- **App:** One identity contract and the product's own accent color from product.json; everything else stays the system's.
  - Open first: `design/identity/calm-precise/contract.json`
  - Checked by: A person judges it.
- **Site:** The same six colors as the app, written from product.json.
  - Open first: `src/styles/tokens.css`
  - Checked by: `make verify`

### [Color](https://developer.apple.com/design/human-interface-guidelines/color)

- **App:** System colors plus one accent with a light and a dark value, written into the asset catalog from product.json.
  - Open first: `tooling/generate/starter.py`
  - Checked by: A person judges it.
- **Site:** Six tokens per appearance. The canon test fails on a color outside them.
  - Open first: `src/styles/tokens.css`
  - Checked by: `tests/canon.test.mjs`

### [Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode)

- **App:** Semantic colors and materials only, so both appearances work. The accent has a dark value.
  - Open first: `templates/starters/apple/Shared/EntryViews.swift`
  - Checked by: gate `native-review`
- **Site:** The page follows the system setting through color-scheme and light-dark().
  - Open first: `src/styles/site.css`
  - Checked by: `tests/site.test.mjs`

### [Icons](https://developer.apple.com/design/human-interface-guidelines/icons)

- **App:** SF Symbols for every interface icon, always with a title.
  - Open first: `templates/starters/apple/App/RootView.swift`
  - Checked by: A person judges it.
- **Site:** The site draws one mark and uses words for everything else.
  - Open first: `src/components/Mark.astro`
  - Checked by: A person judges it.

### [Images](https://developer.apple.com/design/human-interface-guidelines/images)

- **App:** Artwork goes in asset catalogs at every scale.
  - Open first: `design/assets`
  - Checked by: A person judges it.
  - Gap: The starter ships no artwork beyond the placeholder icon and the placeholder mascot.
- **Site:** Screenshots go through the build's image pipeline as sized AVIF and WebP. A budget caps image weight.
  - Open first: `astro.config.mjs`
  - Checked by: `tests/budgets.test.mjs`

### [Immersive experiences](https://developer.apple.com/design/human-interface-guidelines/immersive-experiences)

- **App:** does not apply. visionOS only. The starter builds a window; an immersive space is the product's to add.
- **Site:** does not apply. A web page has no immersive space.

### [Inclusion](https://developer.apple.com/design/human-interface-guidelines/inclusion)

- **App:** The brief names who the product is for and who it leaves out, in plain words.
  - Open first: `templates/generated-app/docs/product/BRIEF.md`
  - Checked by: A person judges it.
  - Gap: No check: a person reads the copy.
- **Site:** The canon's word list keeps copy plain and literal.
  - Open first: `world.md`
  - Checked by: `tests/canon.test.mjs`
  - Gap: The list catches words, not tone.

### [Layout](https://developer.apple.com/design/human-interface-guidelines/layout)

- **App:** System navigation containers and size classes; bars stand on the side on iPhone Duo; no fixed device sizes.
  - Open first: `platforms/ios/ADAPTIVE-LAYOUT.md`
  - Checked by: `make check`, gate `iphone-duo-poses`
- **Site:** One container, one gutter, fluid from 320 px up.
  - Open first: `src/styles/site.css`
  - Checked by: `tests/site.test.mjs`

### [Materials](https://developer.apple.com/design/human-interface-guidelines/materials)

- **App:** System bars and sheets bring their own material. Custom glass is used only where the rules allow.
  - Open first: `core/principles/GLASS-AND-PERFORMANCE.md`
  - Checked by: gate `native-review`
- **Site:** Flat paper surfaces and one hairline; no blur.
  - Open first: `src/styles/site.css`
  - Checked by: A person judges it.

### [Motion](https://developer.apple.com/design/human-interface-guidelines/motion)

- **App:** System transitions; a change of list content animates; the mascot's mood changes in one short move; nothing loops.
  - Open first: `design/motion/README.md`
  - Checked by: A person judges it.
- **Site:** The world and the hero stop under reduced motion and hold a still frame.
  - Open first: `src/world/prefs.ts`
  - Checked by: `tests/site.test.mjs`

### [Privacy](https://developer.apple.com/design/human-interface-guidelines/privacy)

- **App:** Purpose strings, required-reason APIs, and collected data are checked against code and the privacy manifest. A permission is asked for only when the person turns its sensor on.
  - Open first: `config/capabilities/privacy-rules.json`
  - Checked by: `make check`, gate `privacy`
- **Site:** The page states what is collected, from the plan. No cookies, no analytics, no third-party requests.
  - Open first: `src/pages/privacy.astro`
  - Checked by: `tests/site.test.mjs`

### [Right to left](https://developer.apple.com/design/human-interface-guidelines/right-to-left)

- **App:** Leading and trailing alignment and system containers, so the layout mirrors.
  - Open first: `templates/starters/apple/Shared/EntryViews.swift`
  - Checked by: A person judges it.
  - Gap: No right-to-left run is recorded yet.
- **Site:** Logical properties for spacing.
  - Open first: `src/styles/site.css`
  - Checked by: A person judges it.
  - Gap: The page language is fixed to English.

### [SF Symbols](https://developer.apple.com/design/human-interface-guidelines/sf-symbols)

- **App:** Every symbol the starter shows is an SF Symbol named in code or in the sensor catalog.
  - Open first: `config/capabilities/sensors.json`
  - Checked by: A person judges it.
- **Site:** does not apply. SF Symbols are licensed for Apple platforms only. The site draws its own mark.

### [Spatial layout](https://developer.apple.com/design/human-interface-guidelines/spatial-layout)

- **App:** does not apply. visionOS only. The starter builds a window.
- **Site:** does not apply. A web page is flat.

### [Typography](https://developer.apple.com/design/human-interface-guidelines/typography)

- **App:** Text styles only, so type follows the person's size setting on every platform.
  - Open first: `templates/starters/apple/Shared/EntryViews.swift`
  - Checked by: gate `device-journey`
- **Site:** The system face on a six-step scale in rem, with tighter tracking and leading on large sizes.
  - Open first: `src/styles/site.css`
  - Checked by: `tests/canon.test.mjs`

### [Writing](https://developer.apple.com/design/human-interface-guidelines/writing)

- **App:** Labels say what happens in the fewest words. An empty state says what is missing and the action that fixes it.
  - Open first: `design/NATIVE-REVIEW.md`
  - Checked by: gate `native-review`
- **Site:** The canon bans filler words, and every fact on a page comes from product.json.
  - Open first: `world.md`
  - Checked by: `tests/canon.test.mjs`

## Open gaps

- Delight (app): No check: a person judges it at the native review.
- Delight (site): Whether the place is delightful is a person's call.
- App icons (app): The placeholder is not a design. A release needs the product's own icon.
- App icons (site): The example mark is a placeholder.
- Images (app): The starter ships no artwork beyond the placeholder icon and the placeholder mascot.
- Inclusion (app): No check: a person reads the copy.
- Inclusion (site): The list catches words, not tone.
- Right to left (app): No right-to-left run is recorded yet.
- Right to left (site): The page language is fixed to English.
