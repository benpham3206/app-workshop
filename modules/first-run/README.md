# First run module

Use when the app needs something from a new person before it can do its job: a goal, a name, an age. Skip it when the app is useful with no setup. Apple asks for a first run that is "fast, fun, and optional" ([Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding), read 2026-12-14).

## Declare the questions

Select the module and list the questions under `first_run` in `product.json`. Each question is one screen, in this order: the question, one control, and Next at the bottom. Nothing else is on the screen unless you add a `help` line.

```json
"modules": ["first-run"],
"first_run": [
  {"id": "goal", "kind": "choice", "title": "What brings you here?",
   "choices": [{"id": "work", "title": "Work"}, {"id": "home", "title": "Home"}]},
  {"id": "name", "kind": "text", "title": "What should we call you?", "optional": true}
]
```

| `kind` | Control | Also takes |
| --- | --- | --- |
| `choice` | A list to pick one from | `choices`, each with an `id` and a `title` |
| `date` | The system date picker, a wheel on iPhone and iPad | |
| `text` | One line of text | |
| `age` | Apple's age range sheet | `age_gates`, up to three ages at least two years apart |
| `birth-date` | The date picker, for a date of birth | `why`, and `sends_to` with `linked` when the date leaves the device |

Every question takes `optional`, so a person can skip it, and `help`, one line under the question for the rare case that needs it. A new question needs no Swift. Change `product.json` and run the factory's `make update`.

## What the app does

- Every screen after the first has the system's Back button and swipe.
- Each answer is saved the moment it is given, in `first-run.json` in the app's Application Support folder. Quit halfway and the app opens on the same question. Deleting the app or choosing Erase Everything deletes the file.
- An answer the disk would not take stays on screen, and the screen says that it is not saved. The app writes it again at the next change and when it becomes active.
- The file carries a version. An older form is upgraded when the app reads it. When a newer version of the app saved the file, this version asks nothing and leaves it as it is.
- Settings lists the answers under Your Answers. A person changes one there, or deletes them all, and the first run starts again. Delete Answers removes the file first. When the file is still there afterwards, the answers stay and Settings says to choose Delete Answers again.
- A required question added by an update is asked again. An optional one is not.
- The flow is the `first-run` region of the statechart: `asking`, `requesting`, and `done`. `docs/ux/STATES.md` in the app draws it.

The answers are in the `FirstRun` model in `App/FirstRun.swift`. Your app reads them from `firstRun.answers` and decides what each one changes.

## Age: a range before a date

Use `age` when the app needs to know whether a person is old enough. The app asks with Apple's [Declared Age Range](https://developer.apple.com/documentation/declaredagerange) framework and stores the bounds the person or a parent agreed to share, such as 13 to 15. It never gets a date of birth. A refusal, or a device that cannot answer, is recorded as not shared, and the person moves on: decide what your app does then.

- The framework needs iOS 26.0, iPadOS 26.0, or macOS 26.0, which are the starter's floors. It is not on watchOS (read 2026-12-14).
- The factory adds the [`com.apple.developer.declared-age-range`](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.declared-age-range) entitlement in `App.entitlements`. To run on a device, turn on the Declared Age Range capability for your App ID.
- Apple takes up to three gates, and each range must span at least two years ([Requesting people share their age range](https://developer.apple.com/documentation/declaredagerange/requesting-people-share-their-age-range-with-your-app), read 2026-12-14).

## A date of birth

Use `birth-date` only when a range is not enough. A date of birth is personal data the app stores, so:

- `why` is required, and the plan records it.
- The app's privacy manifest and the plan's privacy list name it, as Other Data Types. The site's privacy page is built from that list. `make check` fails when the manifest and the plan disagree, or when `why` is missing.
- The date stays on the device unless `sends_to` names where it goes. Apple's [App privacy details](https://developer.apple.com/app-store/app-privacy-details/) (read 2026-12-14) says data processed only on the device is not "collected" and need not be declared in App Store Connect. The factory lists it anyway, because the app stores it. If your App Store answers follow Apple's definition, say so in your privacy page.
- Nothing is saved until the person picks a day before today.

A date or text question whose title or help asks for a birth date is refused. Use `birth-date`, or `age`.

[App Review guideline 5.1](https://developer.apple.com/app-store/review/guidelines/) (read 2026-12-14) asks apps to collect only what the core job needs, and says what an app for children may ask.

## What it refuses

Only what breaks for a person:

- At the largest text size, a title with a word wider than the screen, or a title too tall to fit above the button. `AppTests/FirstRunShots.swift` measures both and names the question and the sizes.
- A birth date with no reason, and age gates Apple would refuse.

It does not limit how many questions a product asks, or what they ask.

`make test DEVICE=iphone` also draws every question in light, dark, and at the largest text size, into `docs/quality/evidence/first-run/`.

The workshop keeps this module's failure list and reference in `modules/first-run/`. Sources checked 2026-12-14: [Pickers](https://developer.apple.com/design/human-interface-guidelines/pickers), [Entering data](https://developer.apple.com/design/human-interface-guidelines/entering-data), and the pages linked above.
