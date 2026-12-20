# Privacy and security plan

The rows below come from the selection in `product.json`; `docs/engineering/RESOLVED-PLAN.md` says which module declares each one. Finish each row, and add a type under `data` in `product.json` when the app collects more.

Record each data type the app collects, stores, shares, or deletes; the purpose; storage location; retention; permission; and user control. Review included third-party SDKs and required-reason APIs before distribution.

| Data or capability | Purpose | Storage or recipient | User control | Declaration |
| --- | --- | --- | --- | --- |
{{PRIVACY_ROWS}}

## What the Apple starter keeps

`Shared/Stores.swift` lists each place the app keeps data. Export Your Data, Erase Everything, and the Settings switches read that list, and `make check` reports code that keeps something outside it.

| Store | Where | Protection class | In a backup |
| --- | --- | --- | --- |
| Results | `entries.json` in Application Support | Complete unless open, so a result can still be saved after the device locks | Yes |
| First-run answers | `first-run.json` in Application Support | Complete | Yes |
| Badges, pins, sensor switches, reminder, mascot | UserDefaults | The system's default, until the first unlock after a restart | Yes |
| Crash reports | A folder in Application Support | Until the first unlock, because MetricKit delivers reports in the background | The files are excluded. The switch and its date are preferences and are included |
| Spotlight and Siri switch, with the app-intents module | UserDefaults. The index it fills is the system's | The system's default for the switch. The index is made with the results file's class | The switch is included. A new device fills the index again from the results |

Apple describes the classes in [Encrypting your app's files](https://developer.apple.com/documentation/uikit/encrypting-your-app-s-files) and [Data Protection classes](https://support.apple.com/guide/security/data-protection-classes-secb010e978a/web), both read 2026-12-14.

Erase Everything removes every store from the device after one confirmation. It does not reach the results the watch app keeps, a backup made before, or a server. App Review guideline 5.1.1 asks a privacy policy to say how long data is kept and how a person asks for deletion, so say this there. [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/), read 2026-12-14.

### The export file

Export Your Data makes one JSON file named after the app. These are its keys in format 1:

- `app`, `format`, and `exported`, the time in ISO 8601.
- `results`: each result with every saved field. `created` is ISO 8601.
- `answers`: each first-run answer as `id`, `question`, and `answer`. A day is `YYYY-MM-DD`, and an age range has `from` and `through`.
- `settings`: each preference in the list with its value. The times in `badges.earned` and `pins.pinned` are seconds since 1970. A date or data value has no JSON form, so it is written in ISO 8601 or base64.
- `crash_reports`: each saved report as `name` and `report`.
- `attachments`: each file a person put on a result as `result`, `kind`, `name`, `added`, and `file`, the path of that file in the zip. `beside` lists the files kept with it, such as a voice note's words in `transcript.txt`. It is there only when the person has attachments.
- `files`: each file the app cannot read, such as one a newer version saved, as `name`, `why`, and `base64`. It is there only when such a file exists.

## Crash reports

The Apple starter starts with Save Crash Reports off. The person can turn it on in Settings.

- While saving is on, MetricKit can deliver crash and hang reports. The app keeps only reports for problems that began after the person turned the switch on.
- The app stores them in a crash reports folder in Application Support. It asks the system to exclude the folder and each report from backup. If it cannot confirm the exclusion, it does not keep the report. Apple describes the exclusion as a guide for the system. [Backup exclusions](https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup), checked 2026-12-13.
- The person picks a report to send through the share sheet. The starter does not send reports on its own.
- Turning the switch off unsubscribes from MetricKit and deletes saved reports. If deletion fails, Settings shows the failure and the app tries again. Erase Everything does the same and also forgets that the switch was ever set.

Start with Apple's definition of collection. Check whether you or a third-party partner can access data sent off the device for "a period longer than what is necessary to service the transmitted request in real time." Record the recipient and retention for each channel. Someone sharing a file with their own recipient does not in itself give you or a partner access. [App Privacy Details](https://developer.apple.com/app-store/app-privacy-details/), checked 2026-12-13.

If you collect crash reports, treat them as Crash Data. Before choosing optional disclosure, check all of Apple's conditions on the actual submission.

1. Verify that you do not use the data for tracking. Check for links to third-party data for targeted advertising or ad measurement and for sharing with data brokers.
2. Verify that you do not use it for Third-Party Advertising, your own Advertising or Marketing, or Apple's Other Purposes category.
3. Verify that collection is infrequent, optional, and outside the app's primary functionality.
4. Verify that the person submits the data in the app's interface. Make it clear what data the person will submit. Check that their "name or account name is prominently displayed" in the submission form alongside the data and that the person affirmatively chooses to submit it each time.

Disclose collected Crash Data if any condition is missing. Compare the submission UI, privacy policy, and App Store Connect answers. Review those answers again if where reports go or how you use and retain them changes.

Review the crash reports you access in Xcode's Organizer under the same collection definition. Apple handles the system analytics setting that lets people share them.

## Spotlight and Siri

This section applies only to an app with the app-intents module.

- The switch starts off. Until a person turns it on, the app offers nothing to the system's search index. Starting the task from Siri or a shortcut, and picking a result inside a shortcut, work with it off, because the person asks each time.
- With the switch on, the title and date of each result go into a Core Spotlight index on this device, so Spotlight and Siri can find the results. Nothing leaves the device through this module.
- Deleting a result, turning the switch off, and Erase Everything remove from the index. When the system does not confirm a removal, the app keeps a record and asks again. Erase Everything says some data could not be erased.
- Each field you add to the entity is one more thing that leaves the app. Change the switch's words, this section, and the privacy policy with it.
- Only a device shows what Spotlight lists, so check on one that a deleted result is gone from it.
