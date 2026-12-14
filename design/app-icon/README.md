# App icon process

An icon is a product decision. The boilerplate supplies a working placeholder and a process for replacing it, not a shape that every app must share.

## The placeholder

Every generated app has `Shared/AppIcon.icon`, an Icon Composer file wired to the app and the watch app through `ASSETCATALOG_COMPILER_APPICON_NAME`. It is a white ring over a soft disc on the product's accent, so a new app builds and launches with an icon in every appearance from the first run.

The placeholder cannot ship. The generator records a hash of each file in `Shared/AppIcon.icon` in `resources/placeholders.json`, and `make release-check` lists the icon until `icon.json` and each layer in `Assets/` have changed.

## An icon is layers of glass

An Icon Composer icon is a background and up to four groups of layers. Apple: "The groups become the layers in the app icon image the platform renders to give the icon its depth." The system draws each group as Liquid Glass and adds the highlights, refraction, translucency, and shadow itself. You supply flat shapes and choose how each group behaves.

The placeholder shows this with two groups in `icon.json`:

| Group | Layer | Settings | What it shows |
| --- | --- | --- | --- |
| Front | `mark.svg`, the ring | specular, neutral shadow, translucency 0.5 | A solid mark that catches light and casts a shadow on what is behind it. |
| Back | `back.svg`, the disc at 30% opacity | specular, blur 0.5, shadow in the layer's color, translucency 0.7 | A sheet the background shows through, which is what gives the ring depth. |

Rules that follow from Apple's guidance:

- Draw each layer flat, in one color, as its own SVG. "Let the system handle blurring and other visual effects." A layer with a baked-in shadow, gradient, or gloss gets a second one from the system.
- Put the idea in the front group and support it from behind. "Vary opacity in foreground layers to increase the sense of depth and liveliness."
- Keep the same mark in every appearance. Dark, clear, and tinted icons come from the same layers, so a mark that depends on its color disappears in the clear and tinted ones.
- Use four groups at most, and fewer when the idea needs fewer.

## Make the real icon

If the product has a philosophy, choose a design direction first (`docs/design/DESIGN-STEP.md` in the app). The direction fills `design/icon-brief.json` with the icon's idea and motifs, and `make design` shows each icon option under `design/icons/` beside the others before `make icon-choose` makes one the app's icon. The steps below are how each option is built.

1. Write the app's one-sentence purpose and three recognizable visual ideas.
2. Sketch simple silhouettes that work at small sizes and do not depend on text or a screenshot of the UI.
3. Choose one symbol language that fits the selected identity recipe.
4. Open `Shared/AppIcon.icon` in Icon Composer, which ships inside Xcode (Xcode > Open Developer Tool > Icon Composer). Replace `mark.svg` and `back.svg` with your layers, arrange them in groups, and set the background. Use SVG wherever the artwork allows it.
5. Check every appearance with `make icon-preview`. It renders the icon with Apple's `ictool` into `docs/quality/evidence/icon/` and writes `index.html`, which shows each one on a light and a dark ground:
   - iPhone and iPad: default, dark, clear light, clear dark, tinted light, tinted dark
   - Mac: default and dark
   - Watch: default, as a circle
   A tinted icon is drawn in one color, so the mark has to read from its shape alone. A clear icon shows the background through it, so a mark that relies on color contrast disappears.
6. Preview the icon on a Home Screen or Dock, in search, notifications, and against neighboring icons. Test recognition at actual size.
7. Record source artwork, licenses, exported assets, and the decision in the generated project's identity document.

The generated project contains `design/icon-brief.json` and an icon planner. Once a real product promise and visual motifs are filled in, run `make icon-plan` from that project's root. It creates `docs/design/ICON-PLAN.md` with three concept prompts and a production checklist. Use an image-generation tool or designer for exploration, then refine the selected artwork in Icon Composer. A prompt is not a finished app icon.

Keep the source artwork editable under `design/assets/` in a real product.

Apple reference: [App icons HIG](https://developer.apple.com/design/human-interface-guidelines/app-icons). Apple's current guidance describes Icon Composer for iOS, iPadOS, macOS, and watchOS icon layers. Reviewed 2026-09-25. Layer and group facts from [Creating your app icon using Icon Composer](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer), checked 2026-12-13. Rendition names checked against `ictool` 27.2 on 2026-12-13.
