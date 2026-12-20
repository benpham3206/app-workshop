# Review module

Use when the app is in the App Store and you want ratings from people who have used it. The app asks with Apple's own request, once a person has reached results, and the system decides whether anything appears.

## What the starter gives you

Selecting this module adds `App/ReviewRequest.swift` to the iPhone, iPad, and Mac app:

- The moment is a result the person reached: a new badge when the badges module is on, and otherwise their fifth result. The request comes two seconds later, once the result's own feedback has played and the screen has settled.
- It waits while anything is under way: a sheet, the side menu, a failure, or work that is running. A moment that comes then waits until they close.
- It never asks in a person's first three days, never twice for one version of the app, and never within 120 days of the last time.
- The app never says that it asked, never asks from a button, and never offers anything for a rating.
- Settings shows Rate This App when `ReviewLink.appStoreID` holds the app's App Store id. Until then there is no link.

`ReviewRule` is the rule, a value type with the clock passed in. `Store.review` keeps its record in UserDefaults: when the app first opened, how many results the person reached, and when and for which version it last asked. Export lists it and Erase Everything removes it. It travels in a backup, so a new device does not ask again for the same version.

Apple Watch has no review request, so the module adds nothing there.

## What Apple says

- "Ask for a rating only after people have demonstrated engagement with your app or game." "Avoid asking for a rating on first launch or during onboarding". "Avoid interrupting people while they're performing a task or playing a game." "Consider allowing at least a week or two between requests". "The system automatically limits the display of the prompt to three occurrences per app within a 365-day period." ([Ratings and reviews](https://developer.apple.com/design/human-interface-guidelines/ratings-and-reviews), read 2026-12-16)
- "Because this API may not present an alert, don't call it in response to a button tap or other user action." People can also rate from Settings: "you may include a persistent link to your App Store product page in your app's settings or configuration screens", with `action=write-review` added to the address. ([`RequestReviewAction`](https://developer.apple.com/documentation/storekit/requestreviewaction), read 2026-12-16; iOS 16, macOS 13, visionOS 1)
- Guideline 5.6.1 asks apps to use that request and disallows custom review prompts. ([App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/#app-store-reviews), read 2026-12-16)

## Decide

- The moment. Change `ReviewRule.results`, or call `asksForReview` from another place a person finishes something.
- The wait between asks, `ReviewRule.gapDays`.
- `ReviewLink.appStoreID`, once the app has a product page.

## Test

`ReviewRequestTests` checks that the rule never asks twice for one version. In a build from Xcode, StoreKit shows the request every time it is called, so watch for it after a fifth result or a new badge, and check that it never appears over a sheet or while work runs. A TestFlight build never shows it.
