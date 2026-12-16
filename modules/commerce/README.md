# Commerce module

A person pays once, or pays on a schedule, and gets what they paid for at once. If they stop, they keep their work and can still read and export it.

## What the starter gives you

With the `storekit2` option the starter has a purchases screen in Settings, built from Apple's own StoreKit views (`StoreView` for products bought once, `SubscriptionStoreView` for subscriptions), so the price, the subscription terms, and the confirmation sheet are the system's. Beside it are Restore Purchases, Manage Subscription, Request a Refund, and your terms and privacy links from `product.json`. Apple Account sign-in is the system's too: it asks for Touch ID, Face ID, or the account password, and the app never sees any of them.

- A purchase gives access at once. A purchase waiting for Ask to Buy approval says it is waiting. Canceling says nothing. A failed purchase keeps the person's work and says what to do.
- `App/Entitlement.swift` turns purchases into access with plain rules that read no store, so each rule is tested without one: bought once, subscribed, in the billing grace period, expired, billing retry, refunded or revoked, unverified, family shared, upgraded, offline inside and beyond the window, and a clock set back.
- `App/Purchases.swift` asks the App Store, listens to `Transaction.updates` from launch, and finishes a transaction only after the purchase is on disk. Anything the App Store signed wrongly is shown for what it is and never kept.
- `Store.purchases` keeps the App Store's last answer and the last moment the app saw, out of backups. Erase Everything deletes it and does not take away what the person bought: the next launch asks the App Store and finds it again. The confirmation says so.
- `App/ProductCatalog.swift` lists two sample products, one bought once and one subscription, and `AppTests/Products.storekit` holds the same two for Xcode. The generated scheme runs the app against that file. `make release-check` fails while any id in the catalog starts with `sample.`.
- `RevenueCat` has no code here. Choose it in `product.json` and you get the module's contract and this page, and you write the rest.

## What you decide

Product ids and what each one grants (the sample gates nothing: gate your feature with `purchases.access.grantsAccess`), the length of the offline window (`Entitlement.offlineWindow`, three days), whether a purchase bought once also expires offline (it does here), Family Sharing, trial wording, and where Restore and Manage Subscription sit. The policy below is the factory's, not Apple's.

Source checked 2026-09-25: [In-App Purchase](https://developer.apple.com/documentation/storekit/in-app-purchase), [choosing a StoreKit API](https://developer.apple.com/documentation/storekit/choosing-a-storekit-api-for-in-app-purchases).

## Before the first subscription

The Account Holder must agree to the latest Paid Apps Agreement before creating an IAP; the agreement must be **Active** to submit one. Complete tax and banking setup early. Enable the In-App Purchase capability for the app ID and target. Submit the first auto-renewable subscription with a new app version, including review screenshot, localized product and group details, price, and reviewer path. See [agreements](https://developer.apple.com/help/app-store-connect/manage-agreements/sign-and-update-agreements), [first IAP submission](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-purchase), and [capabilities](https://developer.apple.com/documentation/xcode/adding-capabilities-to-your-app) (checked 2026-09-27).

Decide Family Sharing before enabling it: the setting cannot be undone. [Subscriptions](https://developer.apple.com/app-store/subscriptions/) (checked 2026-09-27).

The paywall and store metadata must plainly show the subscription title, duration, price and price per unit where relevant, what a trial becomes, and working Terms of Use and Privacy Policy links. Provide a working restore path and cancellation guidance. Do not call a trial free without showing the later charge. Compare the rendered paywall with the actual StoreKit product. [App Review Guidelines §3.1.2](https://developer.apple.com/app-store/review/guidelines/) (checked 2026-09-27).

## Entitlement failure policy

Specify a bounded offline grace window (for example, three days) from the last **verified** active entitlement; persist signed transaction evidence and its trusted date, not a bare Boolean. A network error within that window may preserve already granted local access. Deny an unverified transaction, a refund or revocation, and access after the window ends; moving the device clock backward never extends access. Honor Apple's configured billing grace period while a verified subscription is in grace. Server-funded or per-use costs require a fresh server-side entitlement decision and fail closed when it cannot be verified. Keep user data readable and exportable after access lapses. These are **factory policy choices**, not Apple guarantees. [Current entitlements](https://developer.apple.com/documentation/storekit/transaction/currententitlements), [subscriptions and grace periods](https://developer.apple.com/app-store/subscriptions/) (checked 2026-09-27).

The window has limits. It counts the time the app has seen on the device clock, so a clock set back cannot give back an ended window the app already saw, but a device kept offline with its clock held still keeps access. Whether `Product.products(for:)` always reaches the App Store is not confirmed, so the check that the App Store answered rests on it throwing when it cannot. If either matters for what you sell, decide on the server, as the policy above says for server costs.

Facts, read 2026-12-15 in the iOS 27.3 and macOS 27.3 SDKs: `StoreView`, `ProductView`, and `SubscriptionStoreView` with `onInAppPurchaseStart` and `onInAppPurchaseCompletion`; `refundRequestSheet(for:isPresented:onDismiss:)`; `manageSubscriptionsSheet(isPresented:)` on macOS only from 27.3, so before that the starter opens `https://apps.apple.com/account/subscriptions` (Apple's StoreKit pages); `Product.SubscriptionInfo.status` for grace and billing retry; `Transaction.currentEntitlements` leaves out refunded and revoked transactions. Not confirmed: where the scheme's StoreKit file path starts (the starter writes `../AppTests/Products.storekit`, from the project file's folder), what the system's Terms and Privacy buttons open when `product.json` has no links, and whether `SKTestSession.buyProduct` can run in a Mac test host: it failed with `StoreKitError.unknown` on 2026-12-15, so the starter has no session tests and the rules are tested on their own.

Run deterministic local StoreKit tests with `SKTestSession`: first purchase; already-owned purchase; Ask to Buy pending then approved/denied; interrupted and failed purchase; app restart and transaction update; explicit restore; trial to first charge to renewal; grace period, billing retry, expiration, refund/revocation; offline within and beyond the chosen grace window; clock rollback; upgrade/downgrade; and server-cost denial when verification is unavailable. Then test App Store Connect configuration and a second-device restore in sandbox, and the release flow in TestFlight. [Testing with Xcode and sandbox](https://developer.apple.com/documentation/storekit/testing-at-all-stages-of-development-with-xcode-and-the-sandbox), [sandbox settings](https://developer.apple.com/help/app-store-connect/test-in-app-purchases/manage-sandbox-apple-account-settings/) (checked 2026-09-27).

## Build vs. buy

| Option | Choose when | Cost and responsibility |
| --- | --- | --- |
| StoreKit 2 (default) | One Apple-only entitlement model; no remote paywall or cross-store state needed. | No vendor fee; own entitlement policy, tests, and any server notifications. |
| RevenueCat `purchases-ios` | A named need for cross-store entitlements, remote paywalls, or managed subscription operations justifies the SDK. | Vendor data processing and exit plan; pricing is free to $2,500 monthly tracked revenue, then 1% on Pro as checked 2026-09-27. Verify current terms before adopting. |

[StoreKit](https://developer.apple.com/documentation/storekit), [RevenueCat pricing](https://www.revenuecat.com/pricing/) (checked 2026-09-27). Keep any RevenueCat `sk_` secret on a server; a public `appl_` SDK key is a different credential.
