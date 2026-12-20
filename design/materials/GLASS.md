# Liquid Glass in the Apple starter

The voice bar uses one `GlassEffectContainer` for its floating controls. Pause and Go On share a morph. With Increase Contrast, the first-run primary action, voice Done button, and badge notice use the primary color for the fill and the background color for the label. The badge notice fades with Reduce Motion.

The glass APIs require iOS 26.0, iPadOS 26.0, or macOS 26.0. These are the starter's minimum versions, so it needs no fallback for earlier versions.

| Surface | Material |
| --- | --- |
| Toolbars, sheets, search, alerts, menus, Mac and iPad sidebars, and the Watch toolbar | The system supplies the material. |
| Recorder, player, drawing viewer, and first-run editor controls inside sheets | Ordinary controls keep the sheet as the single glass layer. |
| List and form rows, including alarms, haptics, mixer and dials, settings, purchases, attachments, and working or unsaved rows | Use the content surface and ordinary controls. |
| Empty-state Start, camera notice, scan buttons, article sharing, drawing notice, medallions, and mascot | Keep the content surface so labels and artwork stay clear. |
| Widgets, Live Activities, camera, and scanner | The system draws these surfaces. |

The side menu panel is intentionally opaque. The starter has no hero image to extend with `backgroundExtensionEffect`.

## What `make check` reports

- `glass-in-list` gives advice when glass appears on a list, form, or row. [Human Interface Guidelines: Materials](https://developer.apple.com/design/human-interface-guidelines/materials), read 2026-12-20.
- `glass-on-glass` gives advice on stacked or nested glass. Give a floating surface one layer and group adjacent glass controls in a `GlassEffectContainer`. [Meet Liquid Glass (WWDC25)](https://developer.apple.com/videos/play/wwdc2025/219/), read 2026-12-20.

Neither rule fails `make check`. The checks read glass written in the same view expression. Review glass applied through a helper or another view type by hand.

The [light](glass/bars-light.png) and [dark](glass/bars-dark.png) images are one-off mock screens added in `be73331`. They show an earlier voice bar and differ from the current code. The capture OS is unknown. Desktop translucency and live refraction require a window on screen.

## Check the Mac window

Nobody has checked the Mac window by eye yet.

Set `"translucent_window": true` in the product spec and generate or update the Apple starter. Open the generated Xcode project, choose the app scheme and **My Mac**, and run it. The Mac app's Settings window stays opaque.

1. Move the main window across a high-contrast desktop. The desktop should show softly through it. Check legibility in light and dark, with the window active and inactive.
2. Open the app's **Settings → Window** and turn **Translucent Window** off. The main window should fade to solid. Turn it back on and confirm the desktop shows through again.
3. In **System Settings → Accessibility → Display**, enable **Reduce Transparency** and **Increase Contrast** one at a time. Each should make the main window solid while the app's switch stays on.

The option defaults to off in the product spec. Products that opt in start with the person's switch on. The window uses SwiftUI's regular material. [Tailor macOS windows with SwiftUI](https://developer.apple.com/videos/play/wwdc2024/10148/), read 2026-12-20.
