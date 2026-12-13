# App icon process

An icon is a product decision. The boilerplate supplies a working placeholder and a process for replacing it, not a shape that every app must share.

## The placeholder

Every generated app has `Shared/AppIcon.icon`, an Icon Composer file wired to the app and the watch app through `ASSETCATALOG_COMPILER_APPICON_NAME`. It is a white ring on the identity's accent, so a new app builds and launches with an icon in every appearance from the first run.

The placeholder cannot ship. The generator records a hash of each file in `Shared/AppIcon.icon` in `resources/placeholders.json`, and `make release-check` lists the icon until both `icon.json` and `Assets/mark.svg` have changed.

## Make the real icon

1. Write the app's one-sentence purpose and three recognizable visual ideas.
2. Sketch simple silhouettes that work at small sizes and do not depend on text or a screenshot of the UI.
3. Choose one symbol language that fits the selected identity recipe.
4. Open `Shared/AppIcon.icon` in Icon Composer, which ships inside Xcode (Xcode > Open Developer Tool > Icon Composer). Replace `mark.svg` with your layers and set the background. Keep each layer a separate vector file so the system can render depth and glass.
5. Check every appearance with `make icon-preview`. It renders the icon with Apple's `ictool` into `docs/quality/evidence/icon/` and writes `index.html`, which shows each one on a light and a dark ground:
   - iPhone and iPad: default, dark, clear light, clear dark, tinted light, tinted dark
   - Mac: default and dark
   - Watch: default, as a circle
   A tinted icon is drawn in one color, so the mark has to read from its shape alone. A clear icon shows the background through it, so a mark that relies on color contrast disappears.
6. Preview the icon on a Home Screen or Dock, in search, notifications, and against neighboring icons. Test recognition at actual size.
7. Record source artwork, licenses, exported assets, and the decision in the generated project's identity document.

The generated project contains `design/icon-brief.json` and an icon planner. Once a real product promise and visual motifs are filled in, run `make icon-plan` from that project's root. It creates `docs/design/ICON-PLAN.md` with three concept prompts and a production checklist. Use an image-generation tool or designer for exploration, then refine the selected artwork in Icon Composer. A prompt is not a finished app icon.

Keep the source artwork editable under `design/assets/` in a real product.

Apple reference: [App icons HIG](https://developer.apple.com/design/human-interface-guidelines/app-icons). Apple's current guidance describes Icon Composer for iOS, iPadOS, macOS, and watchOS icon layers. Reviewed 2026-09-25. Rendition names checked against `ictool` 27.2 on 2026-12-13.
