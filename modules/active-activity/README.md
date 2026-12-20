# Active Activity module

Use when the person starts a task that takes a while and wants to know how it is going without opening the app. A Live Activity shows the task on the Lock Screen and in the Dynamic Island while it runs, and it goes away soon after the task ends. It is for work with a beginning and an end. It is not a place for advertising, and it does not stay on the screen all day. A widget or a Watch complication is a separate module.

## What the starter gives you

Selecting this module adds the activity to the iPhone and iPad app. A Mac and a Watch get nothing from it, because ActivityKit is an iPhone and iPad framework.

- `App/TaskActivity.swift` starts the activity when the first task starts and ends it when the task ends. It follows the task's phase from `AppMain`. A task that saved a result ends as done, one that failed ends as needing attention, and one the person stopped ends as stopped. Done and failed play an alert once. Stopped does not, because the person did it.
- `Widgets/TaskLiveActivity.swift` draws every layout the system asks for: the Lock Screen, StandBy (the Lock Screen layout, which the system scales up), the Dynamic Island compact, minimal, and expanded layouts with all four regions, and the small layout for Apple Watch and CarPlay. Each has a preview.
- A progress bar and a timer that count by themselves. The system draws them from dates, so the app sends no update while time passes. With no expected duration they count up and the bar is a spinner.
- A Stop button while the task works and an Open button after it ends. Both are App Intents (`Shared/TaskActivityIntents.swift`). Stop runs in the app's process, so it stops the real work even when the app is not on screen.
- A state for a task that runs past its expected end, so the activity reads "Taking longer than expected" and not a bar stuck at the end.
- A run the app lost, for example after a crash, is ended the next time a task starts, so a dead activity does not stay on the Lock Screen.
- Nothing starts when the person has turned Live Activities off for the app. The app works the same without one.
- `TaskActivityPush.tokenChanged` is the one function that receives a push token. The starter has no server, so nothing calls it until you set `TaskActivity.pushType`.

The Lock Screen is visible to anyone who holds the phone. Apple: "Live Activities are prominently visible and could be viewed by casual observers ... display an innocuous summary" (Live Activities, read 2026-12-15). So the starter shows "Done", not the result's words. `TaskActivity.showsResult` turns the words on, and the words are marked private so the system can hide them.

## What you decide

- What starts the activity and what ends it. The starter ties both to the first task.
- How long the task takes. Set `TaskActivity.expectedDuration` when the product can say; leave it nil when it cannot.
- Whether the result's words may show on a locked device, and for how long the finished activity stays (`lingers`).
- Whether a server updates the activity. With `pushType` set to `.token` you need the push capability and a server that sends to the token. The starter sets no `aps-environment`, and whether a token arrives without it is not confirmed.
- What a second task does. The starter keeps one running activity and lets the last one linger. A product that runs several tasks at once needs one activity per run.
- The one place Open takes the person.

An activity lives at most eight hours, and Apple suggests short to medium tasks (Live Activities, read 2026-12-15). Update it only when something new is worth showing.

Test Live Activities turned off in Settings, Stop from the Lock Screen while the app is not running, a long result, and the largest text size. None of these can run on this Mac without a device; the previews in `Widgets/TaskLiveActivity.swift` are the way to see each layout.

Sources checked 2026-12-15: [ActivityKit](https://developer.apple.com/documentation/ActivityKit), [Live Activities design](https://developer.apple.com/design/human-interface-guidelines/live-activities), [Adding interactivity to widgets and Live Activities](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities), [LiveActivityIntent](https://developer.apple.com/documentation/appintents/liveactivityintent).
