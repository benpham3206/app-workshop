# Mascot module

Use when a character helps the product: it gives the app a face in the moments that would otherwise be blank, and it shows how things are going before the person reads a word. Skip it when the product is a tool people want to disappear into.

A mascot is a product decision, like the icon. The starter supplies a placeholder and the rules for where it goes. It does not supply your character.

## What the starter gives you

Selecting this module adds three files to every target:

- `Shared/Mascot.swift` is the module, in under 120 lines: the moods (resting, working, pleased, sorry), the switch, and `TaskMascot`, the view that picks a mood. The mood follows the first task's phase, and the mascot is pleased for two seconds after each result. The switch over the phases has no `default`, so a new phase does not compile until someone decides how the mascot looks in it. `TaskMascot` shows the mood through one view, `MascotCharacter(mood:)`.
- `Shared/MascotPlay.swift` is an example. It holds `Dew`, the model of how the placeholder plays, and the `MascotCharacter` that puts Dew on screen. Nothing else in the app names it.
- `Shared/MascotArt.swift` is the placeholder's picture: a drop of glass with two eyes and a glow in the accent color. `make release-check` lists the file until it changes.

To bring your own character, delete `MascotPlay.swift`, `MascotArt.swift`, and `AppTests/MascotPlayTests.swift`, and write a `MascotCharacter` with a name:

```swift
struct MascotCharacter: View {
    static let name = "Sunny"

    let mood: MascotMood

    var body: some View {
        Image(mood == .sorry ? "CharacterSorry" : "CharacterResting")
    }
}
```

Then tell the factory the three files are gone on purpose. `make update` adds any file of its own that is missing, so Dew would come back and the app would hold two `MascotCharacter` views. Add this key to the top-level object in `.apple-scaffold.json`, with a comma between it and the key before it:

```json
"unmanaged": ["AppTests/MascotPlayTests.swift", "Shared/MascotArt.swift", "Shared/MascotPlay.swift"]
```

The name is a plain string, so the app shows it as written in every language.

`make verify-xcode` in the workshop builds the app this way, with a character in place of Dew.

Dew answers touch. A tap ripples from the finger, and every fifth tap gets a different face. A drag carries it and a throw bounces it or splashes it into droplets that gather again. A double tap frosts it and another melts it. It dozes after 25 seconds and wakes when touched. A secondary click on Mac, or a long press elsewhere, opens its other controls, and typing `hi` or `dew` while it has focus gets a reply. The task always wins: while work runs or has failed, Dew shows that face whatever the play. `AppTests/MascotPlayTests.swift` covers each of these on the model, with no screen. `AppTests/MascotTests.swift` covers the moods.

The mascot stands in two places, the empty list and the empty detail column. Both are screens where the app has nothing else to show.

A person can turn the mascot off. `MascotSection` adds a switch to the app's settings, and `TaskPicture` shows a plain symbol in both places while it is off. The switch reads Show and then `MascotCharacter.name`, so it names your character once you replace Dew. The choice is kept in the app's own defaults on the device.

## Where a mascot goes

- In an empty state, the first result, a badge earned, and an error that is the app's fault.
- Never on a screen where the person is working, never over a control, and never in a notification that asks them to come back. A mascot that looks sad because someone skipped a day is a guilt trip.
- When something fails, the mascot is sorry. It does not blame the person.

## Draw it from layers

Build the character the way an app icon is built, from flat layers back to front: a body, the light on the body, and a face. Change only the layer that carries the mood, so the character is the same one in every mood. Supply one picture for each case of `MascotMood`. Use vector art (PDF or SVG in the asset catalog) so it stays sharp at every size and text setting.

Do not put Liquid Glass on the mascot. It is content, and Apple keeps glass for controls and navigation.

## Motion and accessibility

- A change of mood is one short move, and it has a cause: the phase changed or a result arrived. Apple: "Don't add motion for the sake of adding motion."
- Decide what your character does while it waits. Dew blinks every few seconds and dozes after 25, and nothing else moves until someone touches it. It draws no frames while it is still. A character that loops or bobs without a cause takes attention from the task; a toy that answers a touch does not.
- With Reduce Motion on, the picture changes in place. Dew stays where it is: no travel, spin, splash, or blink, and its face and its line still answer.
- VoiceOver skips the mascot. The text beside it already says what happened. Give it a label only where it is the one thing that says so.
- Its size follows the text size.

Before implementation, specify who the character is, a picture for each mood, the screens it stays off, and the license for the artwork. Record the source files and the license under `design/assets/`.

Sources checked 2026-12-13: [Motion](https://developer.apple.com/design/human-interface-guidelines/motion), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), [Images](https://developer.apple.com/design/human-interface-guidelines/images).
