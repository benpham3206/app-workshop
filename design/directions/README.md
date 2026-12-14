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

- `experience` is the scene a person is in when this works. Write the scene, not the features. The app is one way to deliver it, and the same words can later grow into a widget, a watch face, a site, or something that is not an app.
- `feel` is what it should leave a person feeling.
- `never` is what it must not look or feel like.
- `like` is things from the world it resembles. Not apps to copy.
- `ambitions` is where it could go, however far that is from what the factory builds today.

`experience` and `feel` are needed. The rest is optional.

## 2. Get directions

Run `make design-brief`. It prints the philosophy with the rules below, ready to hand to a model. The model, or you, writes `design/directions.json`: three or four directions that differ in kind.

A direction makes three choices and may add more:

| Field | What it chooses | What the factory builds from it |
| --- | --- | --- |
| `type` | A system design (`default`, `rounded`, `serif`, `monospaced`) and, for the default design, a width | `Shared/Typography.swift`, applied to the app, the watch app, and the widgets |
| `color` | One accent and a family of neutrals (`plain`, `warm`, `cool`, `accent`) | The accent color set in light, dark, and both with Increase Contrast on; the site's tokens |
| `icon` | An idea and the motifs it is drawn from | `design/icon-brief.json`, which `make icon-plan` reads |
| `beyond` | Anything else | Nothing. It is recorded with the direction and built by hand |

Each choice carries `answers`, words copied from the philosophy, and `why`, one sentence on how the choice answers them. The check refuses a choice that quotes nothing, so every part of the look can be traced to something you wrote.

## 3. Look and choose

Run `make design`. It checks the directions and writes `docs/design/board/index.html`. For each direction the board shows:

- The app's own first screen, drawn by the app's tests in the Simulator: light, dark, Increase Contrast, the largest text size, and with results in the list.
- Every color in each appearance, and the contrast of each pair the app draws as text.
- The reason for each choice.

Then run `make design-choose DIRECTION=<id>`. It writes the direction into `product.json` as `design`. Run the factory's update (`make update PROJECT=<this folder> APPLY=1` in app-workshop) to apply it. `docs/design/DIRECTION.md` then records the philosophy, the choice, and the reason for each part.

## 4. The icon, last

The icon borrows the chosen colors and mood, so it comes after the direction. Put each option in its own folder under `design/icons/`, as an Icon Composer file (`design/icons/<name>/AppIcon.icon`). `make design` adds them to the board in the six appearances iPhone draws and at small size. `make icon-choose ICON=<name>` makes one the app's icon. `docs/design/APP-ICON.md` covers how an icon is built from layers of glass.

## What is checked, and what is not

The checks are floors. Each one says why it failed.

- Text must read. Apple asks for 4.5:1 for text up to 17 points and 3:1 for larger or bold text, and says to strive for 7:1 for custom colors. The tool moves a derived color only when it falls below that, and `make check` fails a pair below its minimum and prints the pair and its ratio. (Apple, Human Interface Guidelines: [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) and [Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode), read 2026-12-13.)
- The type is a system design, because those follow Dynamic Type and Bold Text with no font file and no license.
- Every choice quotes the philosophy.

Nothing limits what the product may become.

- `beyond` takes anything: a licensed typeface of your own (`docs/design/TYPE.md` has the steps), a drawn world behind the content, sound, a shader, a form that is not an app. It is recorded, never refused.
- `tokens` written by hand in `product.json` win over the derived colors. They are held to the same contrast floor.
- Every file the factory writes is yours once you edit it. The update leaves an edited file alone.

## What the board cannot show

A navigation title is drawn by the system bar, which does not read the app's font design, so it stays in the default design on the board and in the app. The board has no status bar. Haptics, motion, and sound are not in a picture; judge those on a device.
