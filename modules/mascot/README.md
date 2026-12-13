# Mascot module

Use when a character helps the product: it gives the app a face in the moments that would otherwise be blank, and it shows how things are going before the person reads a word. Skip it when the product is a tool people want to disappear into.

A mascot is a product decision, like the icon. The starter supplies a placeholder and the rules for where it goes. It does not supply your character.

## What the starter gives you

Selecting this module adds two files to every target:

- `Shared/Mascot.swift` holds the moods (resting, working, pleased, sorry) and `TaskMascot`, the view that picks one. The mood follows the first task's phase, and the mascot is pleased for two seconds after each result. The switch over the phases has no `default`, so a new phase does not compile until someone decides how the mascot looks in it.
- `Shared/MascotArt.swift` is the placeholder: a round face in the accent color. Replace it with your character. `make release-check` lists the file until it changes.

The mascot stands in two places, the empty list and the empty detail column. Both are screens where the app has nothing else to show.

## Where a mascot goes

- In an empty state, the first result, a badge earned, and an error that is the app's fault.
- Never on a screen where the person is working, never over a control, and never in a notification that asks them to come back. A mascot that looks sad because someone skipped a day is a guilt trip.
- When something fails, the mascot is sorry. It does not blame the person.

## Draw it from layers

Build the character the way an app icon is built, from flat layers back to front: a body, the light on the body, and a face. Change only the layer that carries the mood, so the character is the same one in every mood. Supply one picture for each case of `MascotMood`. Use vector art (PDF or SVG in the asset catalog) so it stays sharp at every size and text setting.

Do not put Liquid Glass on the mascot. It is content, and Apple keeps glass for controls and navigation.

## Motion and accessibility

- A change of mood is one short move, and it has a cause: the phase changed or a result arrived. Apple: "Don't add motion for the sake of adding motion." The mascot does not loop, breathe, or blink while it waits.
- With Reduce Motion on, the picture changes in place.
- VoiceOver skips the mascot. The text beside it already says what happened. Give it a label only where it is the one thing that says so.
- Its size follows the text size.

Before implementation, specify who the character is, a picture for each mood, the screens it stays off, and the license for the artwork. Record the source files and the license under `design/assets/`.

Sources checked 2026-12-13: [Motion](https://developer.apple.com/design/human-interface-guidelines/motion), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), [Images](https://developer.apple.com/design/human-interface-guidelines/images).
