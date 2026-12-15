# The person's data, reference

Apple's pages set the bar for what a person meets and for how the files are kept. Each page below was read on 2026-12-14.

| Property | Page | What it says |
| --- | --- | --- |
| Confirming an erase the person chose | [Action sheets](https://developer.apple.com/design/human-interface-guidelines/action-sheets) | "Make destructive choices visually prominent. Use the destructive style for buttons that perform destructive actions", and "A SwiftUI confirmation dialog includes a Cancel button by default." |
| Why it asks at all | [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts) | "when people take an uncommon destructive action that they can't undo, it's important to display an alert in case they initiated the action accidentally." |
| Sending a copy out | [Activity views](https://developer.apple.com/design/human-interface-guidelines/activity-views) | "Use the Share button to display an activity view." |
| Which protection class a file gets | [Encrypting your app's files](https://developer.apple.com/documentation/uikit/encrypting-your-app-s-files) | "Files containing personal information about the user, or files created directly by the user, always warrant the strongest level of protection." An app that writes in the background uses a class that allows it. |
| What the classes do | [Data Protection classes](https://support.apple.com/guide/security/data-protection-classes-secb010e978a/web) | The default is complete until first user authentication. Apple silicon Macs have no unprotected class. |
| Protected unless open | [completeUnlessOpen](https://developer.apple.com/documentation/foundation/fileprotectiontype/completeunlessopen) | "Files with this type of protection can be created while the device is locked, but once closed, cannot be opened again until the device is unlocked." |
| What travels in a backup | [Optimizing your app's data for iCloud Backup](https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup) | Backups leave out `/tmp` and `/Library/Caches`. An app marks other files it wants left out. The mark "exists only to provide guidance to the system". |
| What a computer backup holds | [Backup methods for iPhone or iPad](https://support.apple.com/en-us/108771) | "A computer backup includes almost all of your device's data and settings". |
| The mark on the person's own files | [isExcludedFromBackup](https://developer.apple.com/documentation/foundation/urlresourcevalues/isexcludedfrombackup) | It "should not be used on user documents". |
| Deletion | [App Review Guidelines, 5.1.1](https://developer.apple.com/app-store/review/guidelines/) | 5.1.1(i) asks the privacy policy to say how a person can ask for their data to be deleted. 5.1.1(v) asks for account deletion in the app when the app lets a person create an account. The starter has no accounts. |

## The default without these

A "Delete All Data" button that empties UserDefaults and removes one JSON file, with a message that says only "Are you sure?". An export that writes the app's own file out as it is, with dates as seconds since 2001. A migration that overwrites the old file in place. A Settings screen of text that explains privacy.

The starter departs from each. The erase names what goes, the export is a documented file a script can read, a migration writes beside the old file and reads it back, and Settings holds two rows.
