# Materials

A material is what an app draws behind its empty list and its first run, so that two apps from this factory do not look alike. It is a list of small textures, drawn one over another. Each identity names a recipe, and `material` in `product.json` can choose another, none, or layers of your own.

![The three identities' materials, in light and dark](identities.png)

| Identity | Recipe | Why it fits |
| --- | --- | --- |
| Calm / Precise | `paper`: clouding, crossed fibers, grain | Its recipe asks for quiet content surfaces and sustained reading. Paper is what people already read on for hours. |
| Dark / Technical | `grid`: a fine grid with a heavier line every fifth square | Its recipe is about exact values and control. A measuring grid is the ground those are read against. |
| Playful / Kinetic | `halftone`: accent dots that shrink in diagonal bands | Its recipe asks for one motif with simple geometry. The bands give the dots movement while they stay still. |

Three more recipes show what else the same textures make. `polka` is soft and round, `speckle` is grain alone, and `arcade` is scanlines under a diamond lattice.

![polka, speckle, and arcade](others.png)

## Make your own

Name a recipe, or list layers. They draw in order.

```json
"material": "polka"
```

```json
"material": [
  {"texture": "cloud", "strength": 4, "scale": 80},
  {"texture": "dots", "ink": "accent", "strength": 25, "scale": 20, "weight": 30, "wave": 60}
]
```

Every layer takes `texture`, `strength` (1 to 100 percent), and `ink` (`text`, the default, or `accent`). Both inks follow Light and Dark Mode. Each texture also reads its own knobs, and the factory refuses a knob a texture does not read.

| Texture | Knobs |
| --- | --- |
| `grain` | `scale`: the size of a speck in points |
| `cloud` | `scale`: the size of a patch. `stretch`: how many times longer than wide, which makes fibers. `angle` |
| `lines` | `scale`: the spacing. `weight`: the line width, as a percentage of the spacing. `angle` |
| `dots` | `scale`: the spacing. `weight`: the dot diameter, as a percentage of the spacing. `angle`. `wave`: how far dots shrink in diagonal bands, 0 to 100 |

The shaders are `App/Textures.metal` in the app. `Shared/Materials/` holds the list of layers and the views that draw them. A screen with a feel of its own, such as one level of a game, can pass its own layers to `materialBackground(layers:)`. A new texture is one more shader function, one case in `TextureLayer`, and one row in `tooling/materials.py`.

## Where it draws

The material is behind the empty list on iPhone, iPad, and Mac, and behind the first run on iPhone and iPad. It is cut away around the message, or the text has a plain ground, so text contrast is the same as without it. Sheets and lists with text stay plain. On a Mac the first run stays plain because its grouped rows are see-through.

The background is plain with Reduce Transparency, Increase Contrast, an accessibility text size, or Low Power Mode on. Apple Watch is always plain: the SwiftUI interface in the Xcode 27.3 SDK marks `ShaderLibrary` unavailable on watchOS (read 2026-12-16). Nothing animates, so Reduce Motion needs no other version.

## The Metal Toolchain

An app with a material needs Xcode's Metal Toolchain: `xcodebuild -downloadComponent metalToolchain` ([Apple](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components), read 2026-12-16). An app generated with `"material": "none"` has no shader file and does not need it. An app that already has one also needs `App/Textures.metal` deleted, because `make update` never deletes a file.

## The pictures

`python3 design/materials/render.py` draws the pictures with the starter's own shaders and views, without opening a window. It fails if a recipe draws nothing, or if a material changes a pixel of the message over it. The pictures are Mac renders of a stand-in screen with the system's blue accent. They do not show how an iPhone composes them.
