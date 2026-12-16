# Widgets module

Use when the person wants to see what matters from the app without opening it: the newest results on the Home Screen, the Lock Screen, StandBy, and the Mac desktop, and a button that starts the task. A Live Activity for work that has a beginning and an end is a separate module, and so are Control Center controls.

## What the starter gives you

Selecting this module adds one widget in every family each platform has.

- One widget that draws a small card, a list that fits the room it is given, and three Lock Screen slots (a count, the newest result, and one line). It also draws for the extra large iPad and Mac sizes, and the extra large portrait size on iOS 27 and macOS 27. Each family has a preview, and each preview has a state with words, one without words, and one with no results.
- The widget reads one small file, the snapshot, in the app group's shared folder. It never reads the app's own files. `App/GlanceFeed.swift` writes the snapshot when the results, the pins, or the words choice change, compares it with the file that is there, and reloads the widgets only if the two differ. The widget's timeline has no expiry of its own, so it spends none of the system's reload budget.
- A result the person pinned shows first, with a pin. With the attachments module, a result shows how many things are attached.
- The widget's settings have one choice: which result comes first. Left empty it is the newest. A result the person deleted leaves the order as it was, so the widget never shows an empty spot.
- A Start button on the larger widgets, an App Intent that brings the app forward and runs the first task.
- A new result puts the widget forward in the Smart Stack for an hour (`Provider.fresh`).
- A Settings section, "Show Words in Widgets", on by default. Off, the snapshot holds no title, so no widget can show one. On, the title is marked private, so a locked device shows a bar where the system hides it.
- The snapshot is `Store.glance` in `Shared/Stores.swift`. Erase Everything removes the file, and the export lists the choice. The file is protected until the first unlock after a restart, so a widget can read it on a locked device, and it stays out of backups.

The app group is `group.<your bundle id>`. The workshop writes it into the app's and the widget extension's entitlements, and `Product.appGroup` names it for the code. An unsigned Mac build leaves the entitlement out, and the widget then shows its empty state.

## What you decide

- What a result is on a widget. The starter shows the title and when it was made. Put your product's one fact in `GlanceSnapshot.Item`, and raise `Store.glance.version` if its form changes.
- Whether words show by default. The starter turns them on and lets the person turn them off. A product whose results are sensitive should start them off.
- What the Start button does, and whether the widget needs one.
- Where a tap goes. The starter opens the app. Opening one result needs a link the app reads, which the starter does not add.
- How long a result stays important in the Smart Stack.
- Whether to ship Apple Watch complications. The Watch is not part of this slice: a watch app needs its own widget extension, and the starter does not build one.

Sizes come from the system. The list asks how much room it has and draws as many rows as fit, so no table of sizes is in the code, and a new size needs no change.

Source checked 2026-12-15: [Adding interactivity to widgets and Live Activities](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities). The widget families, rendering modes, and `AppIntentTimelineProvider` were read in the iOS 27.3 SDK's WidgetKit interface on the same day. Source checked 2026-09-25: [WidgetKit strategy](https://developer.apple.com/documentation/widgetkit/developing-a-widgetkit-strategy/), [additional appearances](https://developer.apple.com/documentation/widgetkit/preparing-widgets-for-additional-contexts-and-appearances).
