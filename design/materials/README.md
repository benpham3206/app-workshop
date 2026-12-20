# Materials

A material is what an app draws behind its empty list, so that two apps from this factory do not look alike. It is a list of layers applied in order. A **texture** paints ink. A **finish** takes everything before it as a relief, where more ink stands higher, and lights it, splits light into colors on it, or shows it on an arcade tube.

Each identity names a recipe, and `material` in `product.json` can choose another, none, or layers of your own.

![The three identities' materials, in light and dark](identities.png)

| Identity | Recipe | Why it fits |
| --- | --- | --- |
| Calm / Precise | `paper`: clouding, crossed fibers, grain | Its recipe asks for quiet content surfaces and sustained reading. Paper is what people already read on for hours. |
| Dark / Technical | `grid`: a fine grid with a heavier line every fifth square | Its recipe is about exact values and control. A measuring grid is the ground those are read against. |
| Playful / Kinetic | `halftone`: accent dots that shrink in diagonal bands | Its recipe asks for one motif with simple geometry. The bands give the dots movement while they stay still. |

## The louder ones

No identity uses these. A product chooses them.

![Four finishes, each at two settings: sand under a low and a higher sun, holographic foil tipped two ways, leather lit from two sides, and an arcade tube flat and curved](finishes.jpg)

![Polka, speckle, arcade, sunset, holofoil, leather, and water](others.jpg)

| Recipe | What it is |
| --- | --- |
| `sunset` | sand ripples under a low sun: `waves`, `grain`, then `light` |
| `holofoil` | holographic foil pressed into cells: `cells`, then `foil` |
| `leather` | pebbled hide under a lamp: `cells`, `grain`, then `light` |
| `water` | two swells with a wet glint: `waves` twice, then `light` |
| `arcade` | a diamond lattice on a curved tube: `lines` twice, then `screen` |
| `polka` | large and small soft dots |
| `speckle` | grain alone |

## Make your own

Name a recipe, or list layers.

```json
"material": "holofoil"
```

```json
"material": [
  {"texture": "dots", "ink": "accent", "strength": 25, "scale": 20, "weight": 30, "wave": 60},
  {"finish": "screen", "curve": 40, "fringe": 2, "glow": 50}
]
```

Any stack of textures takes any finish, and finishes stack too: `foil` then `screen` is a holographic cabinet. A finish needs a texture before it. The factory refuses a knob that a texture or finish does not read, and a value outside its range.

A texture takes `strength` (how opaque its ink is, 1 to 100 percent, which is also how high it stands) and `ink` (`text`, the default, or `accent`). Both inks follow Light and Dark Mode. Lengths are in points and angles in degrees, clockwise.

| Texture | Knobs |
| --- | --- |
| `grain` | `scale`: the size of a speck |
| `cloud` | `scale`: the size of a patch. `stretch`: how many times longer than wide, which makes fibers. `angle` |
| `lines` | `scale`: the spacing. `weight`: the line width, percent of spacing. `angle` |
| `dots` | `scale`: the spacing. `weight`: the dot diameter, percent of spacing. `angle`. `wave`: how far dots shrink in diagonal bands, 0 to 100 |
| `cells` | `scale`: the size of a cell. `weight`: how far its edge rounds off, percent of its size |
| `waves` | `scale`: the distance between ridges. `angle`. `bend`: how far a ridge strays, 0 to 200 percent |

A finish takes `strength` too, 100 unless set.

| Finish | Knobs |
| --- | --- |
| `light` | `sun`: degrees above the horizon, 1 to 90, which also sets its color. `angle`: where it is, clockwise from the top. `depth`: how high solid ink stands, up to 200 points. `gloss`: 0 to 100 |
| `foil` | `pitch`: grooves to the millimeter, 300 to 2000. `angle`: across the grooves. `depth`. `gloss` |
| `screen` | `curve`: 0 to 100. `fringe`: red and blue out of line, 0 to 8 points. `lines`: points between scanlines, 2 to 16. `glow`: 0 to 100 |

A foil also answers to `materialTilt`, from -1 to 1 each way. Nothing sets it. Bind it to a drag, a pointer, or the device's motion:

```swift
content.materialBackground()
    .environment(\.materialTilt, CGSize(width: drag.width / 200, height: drag.height / 200))
```

The shaders are `App/Materials.metal` in the app. `Shared/Materials/` holds the list of layers and the views that draw them. A screen with a feel of its own, such as one level of a game, can pass its own layers to `materialBackground(layers:)`. A new texture or finish is one more shader function, one case in `MaterialLayer`, and one row in `tooling/materials.py`.

[reference.md](reference.md) says which traits of the real thing each finish models, what it leaves out, and what else these shaders could reach.

## Where it draws

The material is behind the empty list on iPhone, iPad, and Mac, cut away around the message so that the text sits on the plain page. On iPhone and iPad the first run also draws a material made of textures alone, such as the three identities', with a plain ground behind its text. A material with a finish leaves the first run plain, since its textures are there to be lit and are loud by themselves. Sheets and lists stay plain. On a Mac the first run stays plain because its grouped rows are see-through.

The background is plain with Reduce Transparency, Increase Contrast, an accessibility text size, or Low Power Mode on. Apple Watch is always plain: the SwiftUI interface in the Xcode 27.3 SDK marks `ShaderLibrary` unavailable on watchOS (read 2026-12-16). Nothing animates on its own, and Reduce Motion also stops a foil from answering to `materialTilt`.

## The Metal Toolchain

An app with a material needs Xcode's Metal Toolchain: `xcodebuild -downloadComponent MetalToolchain` ([Apple](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components), read 2026-12-16). An app generated with `"material": "none"` has no shader file and does not need it. An app that already has one also needs `App/Materials.metal` deleted, because `make update` never deletes a file.

## The pictures

`python3 design/materials/render.py` draws the pictures with the starter's own shaders and views, without opening a window. It fails if a recipe draws nothing, if a material changes a pixel of the message over it, if a finish comes out faded, or if a showpiece's two settings look the same. The pictures are Mac renders of a stand-in empty list with the system's blue accent. No one has seen these materials on an iPhone, iPad, or Mac screen, or the first run with one, and their cost has not been measured on a device.
