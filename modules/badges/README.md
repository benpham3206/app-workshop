# Badges module

Use when the app has results worth marking, such as a first finished routine or the hundredth. A badge here is an award. It is not a status label and not the number on the app icon.

A badge is earned once, for something the person did, and it is never taken away. Do not give one for opening the app, and do not build a streak that a missed day resets to zero. That turns a reward into a debt. The app must work the same for someone who never looks at a badge.

## What the starter gives you

Selecting this module adds `App/Badges.swift` to the iPhone, iPad, and Mac app:

- `Badge.all`, three badges earned at 1, 5, and 25 finished results. Replace them with your product's results. Keep an id once it ships, because the id is what is saved.
- `BadgeShelf`, which counts finished results and records when each badge was earned, in UserDefaults. Deleting a result takes nothing back.
- A Badges sheet, opened from the toolbar. An earned badge shows its date. An unearned one shows a progress ring and "3 of 5".
- A notice at the bottom of the window when a badge is earned. It leaves after five seconds, and a tap on it opens the sheet. VoiceOver announces it.

## Draw a badge from layers

A badge's picture is built the way an app icon is, from flat layers back to front: a disc, an edge that catches the light, and a symbol. `Medallion` in `App/Badges.swift` draws the starter's from the accent color and an SF Symbol. For your own art, keep each layer flat and in one color, and let the layers carry the depth.

Liquid Glass is for controls and navigation. Apple: "Don't use Liquid Glass in the content layer." A badge in a list or a grid is content, so the medallion has no glass. The earned notice is a button that floats above the content, so it uses the system's glass button style where the system has one and a bordered button elsewhere.

Before implementation, specify the event that earns each badge, what the person sees when they earn one, what a badge shows before it is earned, and whether badges follow the person to another device. Test a badge earned exactly at its goal, a relaunch, two windows open at once, the largest text size, and a long translated title.

Sources checked 2026-12-13: [Game Center achievements](https://developer.apple.com/design/human-interface-guidelines/game-center), [Materials](https://developer.apple.com/design/human-interface-guidelines/materials), [Motion](https://developer.apple.com/design/human-interface-guidelines/motion).
