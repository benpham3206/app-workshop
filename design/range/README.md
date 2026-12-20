# Five expressions from the Apple starter

Each column uses a different product spec. The first four rows show first run, saved results, a result detail, and settings. The fifth shows the material behind empty results. The renders use the generated Mac views with sample results at 420 × 570 points. The results row shows the content pane. Window bars and native tab chrome depend on a live window.

| | [Stillroom](stillroom.json) | [Switchyard](switchyard.json) | [Pocket Zoo](pocket-zoo.json) | [Folio](folio.json) | [Signal Room](signal-room.json) |
| --- | --- | --- | --- | --- | --- |
| First run | ![](stillroom/first-run.png) | ![](switchyard/first-run.png) | ![](pocket-zoo/first-run.png) | ![](folio/first-run.png) | ![](signal-room/first-run.png) |
| Results | ![](stillroom/list.png) | ![](switchyard/list.png) | ![](pocket-zoo/list.png) | ![](folio/list.png) | ![](signal-room/list.png) |
| Detail | ![](stillroom/detail.png) | ![](switchyard/detail.png) | ![](pocket-zoo/detail.png) | ![](folio/detail.png) | ![](signal-room/detail.png) |
| Settings | ![](stillroom/settings.png) | ![](switchyard/settings.png) | ![](pocket-zoo/settings.png) | ![](folio/settings.png) | ![](signal-room/settings.png) |
| Empty results | ![](stillroom/empty.png) | ![](switchyard/empty.png) | ![](pocket-zoo/empty.png) | ![](folio/empty.png) | ![](signal-room/empty.png) |

From the workshop root, run `python3 design/range/render.py dist/range-build dist/range-images` with Xcode and the Metal Toolchain. Use a fresh build folder. The renderer needs macOS on Apple silicon. It writes PNGs without opening a window.

Stillroom and Folio share the clearest family resemblance, with serif titles and outlined first-run buttons. Stillroom uses a feed. Folio arranges its results on a shelf and uses a side menu on compact iPhone. Switchyard compresses its feed into a smaller scale. Pocket Zoo puts its first action above the results and uses larger rounded controls. Signal Room uses tabs and a dark palette. All five still share their native settings groups. The gallery is a static Mac rendering of the views. Motion, haptics, system navigation, and the full accessibility audit need runtime checks.
