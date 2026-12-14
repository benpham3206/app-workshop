# Privacy and security plan

The rows below come from the selection in `product.json`; `docs/engineering/RESOLVED-PLAN.md` says which module declares each one. Finish each row, and add a type under `data` in `product.json` when the app collects more.

Record each data type the app collects, stores, shares, or deletes; the purpose; storage location; retention; permission; and user control. Review included third-party SDKs and required-reason APIs before distribution.

| Data or capability | Purpose | Storage or recipient | User control | Declaration |
| --- | --- | --- | --- | --- |
{{PRIVACY_ROWS}}

## Crash reports

Every app has `App/CrashReports.swift`. It decides what the app does with crash and hang reports, and it starts off.

- The person turns on Save Crash Reports in Settings. Until then the app does not subscribe to MetricKit and keeps nothing.
- When it is on, MetricKit hands the app a diagnostic report, usually the next time the app launches. The app keeps only reports for problems that began after the switch was turned on, and writes each one to Application Support on this device.
- The person sends a report by choosing it in Settings, which opens the share sheet. The app never sends one by itself, and it has no server.
- Turning the switch off unsubscribes and deletes every saved report.

App Store Connect treats crash logs as Crash Data. Apple's App Privacy page says data is optional to disclose when it is not used for tracking or advertising, is collected only in infrequent cases outside the app's main purpose, and the person chooses to provide it each time. A report the person shares one at a time from the share sheet fits that description. Read the current page before answering, and answer again if the app starts sending reports on its own or to a third-party crash service. [App privacy details](https://developer.apple.com/app-store/app-privacy-details/) (checked 2026-12-13).

Crashes from people who share analytics with developers also appear in Xcode's Organizer. Apple collects those, and the app has no code for them.
