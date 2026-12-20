import Foundation
import os

/// Every place the app keeps something the person made or chose, each declared once.
///
/// Export, Erase Everything, the Settings switches, and the tests read this list. Declare a new file
/// or key here before you use it: `make check` reports code that keeps something without it.
///
/// Protection classes follow Apple's "Encrypting your app's files", read 2026-12-14:
/// https://developer.apple.com/documentation/uikit/encrypting-your-app-s-files
/// Backups follow Apple's "Optimizing your app's data for iCloud Backup", read 2026-12-14:
/// https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup
nonisolated enum Store: String, CaseIterable, Sendable {
    /// The results. One can arrive after the person locks the device.
    case results
    /// The results as an app with the sync option keeps them: one file for the device's own scope, in a folder of its own,
    /// beside this installation's token. Erase and export cover it in every app, so a later version that no longer
    /// has the module still erases and exports what an earlier one saved.
    case sync
    /// The first run's answers, which can include a date of birth. Written only while the app is on screen.
    case answers
    /// How many results were finished, and when each badge was earned.
    case badges
    /// Which sensors are on.
    case sensors
    /// Whether the daily reminder is on, and its time.
    case reminder
    /// Which notifications and styles are on, their times, whether a Lock Screen may show a result's name, and a place the
    /// person set. The system holds the schedules and what was delivered, and Erase Everything clears both.
    case notifications
    /// The last timer length and whether the Lock Screen may show an alarm's label. The system keeps the alarms.
    case alarms
    /// Whether the mascot is shown.
    case mascot
    /// Whether a running task and a timer's countdown show as Live Activities, in the Dynamic Island and on the Lock Screen.
    case liveActivity
    /// Saved crash reports and whether the app saves them. MetricKit delivers one in the background.
    case crashReports
    /// Whether results are offered to Spotlight and Siri, and a record of a removal the system has not confirmed.
    /// The index itself is the system's, so the app removes from it what the person removes from the app.
    case searchIndex
    /// What a person put on their results, with the attachments module: one folder for each result, and in it one for
    /// each thing. A recording can end after the person locks the device.
    case attachments
    /// Which results are pinned to the top of the list, and when each was pinned. They stay on this device.
    case pins
    case articles
    /// What the App Store last said the person bought, when it said so, and the latest moment the app has seen on the clock.
    /// It is a record of the App Store's answer, not something the person made, so Erase Everything deletes it and the next
    /// launch asks the App Store again. What a person bought stays with their Apple Account.
    case purchases
    /// How strongly the app plays haptics, from 0 to 1.
    case haptics
    /// When the app first opened, how many results the person reached, and when and for which version it last asked for a
    /// rating, so it never asks too soon or twice for one version.
    case review
    /// What the widgets show: a short copy of the newest results in the app group's shared folder, which the app writes and the
    /// widgets read. It is a copy, so Erase and Export treat the results as the person's data and this as a leftover to remove.
    case glance
    /// Whether the Mac app's window lets the desktop show through.
    case window

    /// The UserDefaults keys. An update reads a key back, so keep each one once it has shipped.
    enum Key {
        static let badgeCount = "badges.count"
        static let badgesEarned = "badges.earned"
        static let sensorsOn = "sensors.on"
        static let reminderOn = "reminder.on"
        static let reminderMinute = "reminder.minute"
        static let noticesOn = "notifications.on"
        static let noticesWeekday = "notifications.weekday"
        static let noticesWeeklyMinute = "notifications.weeklyMinute"
        static let noticesOnceAt = "notifications.onceAt"
        static let noticesDelay = "notifications.delayMinutes"
        static let noticesShowNames = "notifications.showNames"
        static let noticesQuiet = "notifications.quietStart"
        static let noticesPlace = "notifications.place"
        static let noticesAway = "notifications.away"
        static let noticesToken = "notifications.pushToken"
        static let alarmsMinutes = "alarms.timerMinutes"
        static let alarmsShowLabel = "alarms.showLabel"
        static let mascotShown = "mascot.shown"
        static let liveActivityOn = "liveActivity.on"
        static let crashReportsOn = "crashReports.on"
        static let crashReportsSince = "crashReports.since"
        static let crashReportsDeleteFolder = "crashReports.deleteFolder"
        static let crashReportsDeleteFiles = "crashReports.deleteFiles"
        static let searchIndexOn = "searchIndex.on"
        static let searchIndexUnconfirmed = "searchIndex.unconfirmed"
        static let pinned = "pins.pinned"
        static let hapticsStrength = "haptics.strength"
        static let glanceWords = "glance.words"
        static let reviewFirstSeen = "review.firstSeen"
        static let reviewLastAsked = "review.lastAsked"
        static let reviewLastVersion = "review.lastVersion"
        static let reviewReached = "review.reached"
        static let translucentWindow = "window.translucent"
    }

    /// What it holds, in the words the person reads before erasing it.
    var holds: LocalizedStringResource {
        switch self {
        case .results, .sync: "your results"
        case .answers: "your answers"
        case .badges: "your badges"
        case .sensors, .reminder, .mascot, .liveActivity, .haptics, .notifications, .alarms, .window: "your settings"
        case .crashReports: "saved crash reports"
        case .searchIndex: "your Spotlight entries"
        case .attachments: "your attachments"
        case .pins: "your pins"
        case .articles: "your article reading history"
        case .purchases: "what this device remembers about your purchases"
        case .glance: "what your widgets show"
        case .review: "when the app asked for a rating"
        }
    }

    /// Whether this build of the app can have it. Erase and export cover every store either way,
    /// so data from a module a later version dropped goes too.
    var isInThisApp: Bool {
        switch self {
        case .results, .crashReports:
            return true
        case .sync:
            #if MODULE_SYNC_CLOUDKIT
            return true
            #else
            return false
            #endif
        case .answers:
            #if MODULE_FIRST_RUN
            return true
            #else
            return false
            #endif
        case .badges:
            #if MODULE_BADGES
            return true
            #else
            return false
            #endif
        case .sensors:
            #if SENSORS
            return true
            #else
            return false
            #endif
        case .reminder, .notifications:
            #if MODULE_NOTIFICATIONS
            return true
            #else
            return false
            #endif
        case .alarms:
            #if MODULE_ALARMS && os(iOS)
            return true
            #else
            return false
            #endif
        case .mascot:
            #if MODULE_MASCOT
            return true
            #else
            return false
            #endif
        case .liveActivity:
            #if (MODULE_ACTIVE_ACTIVITY || MODULE_ALARMS) && os(iOS)
            return true
            #else
            return false
            #endif
        case .searchIndex:
            #if MODULE_APP_INTENTS
            return true
            #else
            return false
            #endif
        case .attachments:
            #if MODULE_ATTACHMENTS
            return true
            #else
            return false
            #endif
        case .pins:
            #if MODULE_PINS
            return true
            #else
            return false
            #endif
        case .articles:
            #if MODULE_ARTICLES && !os(watchOS)
            return true
            #else
            return false
            #endif
        case .purchases:
            #if MODULE_COMMERCE_STOREKIT2
            return true
            #else
            return false
            #endif
        case .haptics:
            #if MODULE_HAPTICS
            return true
            #else
            return false
            #endif
        case .glance:
            #if MODULE_WIDGETS
            return true
            #else
            return false
            #endif
        case .review:
            #if MODULE_REVIEW && !os(watchOS)
            return true
            #else
            return false
            #endif
        case .window:
            #if os(macOS)
            return Product.translucentWindow
            #else
            return false
            #endif
        }
    }

    /// The version of the stored form. Raise it when the form changes, and add the step from the old one.
    var version: Int {
        switch self {
        case .results, .answers: 2
        // The version of the sync core's file form, which a test of the sync option holds equal to this.
        case .sync: 1
        case .badges, .sensors, .reminder, .mascot, .liveActivity, .crashReports, .searchIndex, .attachments, .pins, .purchases, .haptics: 1
        case .notifications, .alarms: 1
        case .articles, .glance, .review, .window: 1
        }
    }

    /// The name of its versioned file in Application Support.
    var file: String? {
        switch self {
        case .results: "entries.json"
        case .answers: "first-run.json"
        case .purchases: "purchases.json"
        case .sync, .badges, .sensors, .reminder, .mascot, .liveActivity, .crashReports, .searchIndex, .attachments, .pins: nil
        case .notifications, .alarms: nil
        case .articles, .haptics, .review, .window: nil
        // In the app group's folder, not Application Support. `GlanceFile` names it.
        case .glance: nil
        }
    }

    /// Every name it can leave in Application Support, the copies beside its file included: the upgrade copy and each
    /// unreadable file that was set aside.
    var files: [String] {
        file.map { [$0, VersionedFile.nextName($0)] + VersionedFile.asideNames($0) } ?? []
    }

    /// The folder in Application Support whose files are all its own.
    var folder: String? {
        switch self {
        case .crashReports: "Crash Reports"
        case .sync: "Sync"
        case .attachments: "Attachments"
        case .articles: "Articles"
        case .results, .answers, .badges, .sensors, .reminder, .mascot, .liveActivity, .searchIndex, .pins, .purchases: nil
        case .notifications, .alarms, .haptics, .glance, .review, .window: nil
        }
    }

    /// The token that names this installation, in the sync folder. The mark that leaves it out of backups is what lets a
    /// restored file be told from one this installation wrote. Export leaves it out, since it holds nothing of the person's.
    static let installationToken = "installation"
    static let articleReadFile = "read.json"

    var keys: [String] {
        switch self {
        case .results, .sync, .answers, .attachments, .purchases, .articles: []
        case .badges: [Key.badgeCount, Key.badgesEarned]
        case .sensors: [Key.sensorsOn]
        case .reminder: [Key.reminderOn, Key.reminderMinute]
        case .notifications:
            [
                Key.noticesOn, Key.noticesWeekday, Key.noticesWeeklyMinute, Key.noticesOnceAt, Key.noticesDelay,
                Key.noticesShowNames, Key.noticesQuiet, Key.noticesPlace, Key.noticesAway, Key.noticesToken,
            ]
        case .alarms: [Key.alarmsMinutes, Key.alarmsShowLabel]
        case .mascot: [Key.mascotShown]
        case .liveActivity: [Key.liveActivityOn]
        case .crashReports:
            [Key.crashReportsOn, Key.crashReportsSince, Key.crashReportsDeleteFolder, Key.crashReportsDeleteFiles]
        case .searchIndex: [Key.searchIndexOn, Key.searchIndexUnconfirmed]
        case .pins: [Key.pinned]
        case .haptics: [Key.hapticsStrength]
        case .glance: [Key.glanceWords]
        case .review: [Key.reviewFirstSeen, Key.reviewLastAsked, Key.reviewLastVersion, Key.reviewReached]
        case .window: [Key.translucentWindow]
        }
    }

    /// The data protection class of its files. Nil for a store kept in UserDefaults, which the system protects.
    var protection: FileProtectionType? {
        switch self {
        // Can be written after the device locks, and is closed to a locked device once saved. The sync store holds the same
        // results, so it keeps the class they had. A background fetch may need another, and the adapter that fetches decides.
        case .results, .sync, .attachments: .completeUnlessOpen
        // Apple asks for the strongest class for a person's own data, and these are written only on screen.
        case .answers, .articles: .complete
        // Written in the background, and marked out of backup right after.
        case .crashReports: .completeUntilFirstUserAuthentication
        // Written when a transaction arrives, which can be in the background, and marked out of backup right after.
        case .purchases: .completeUntilFirstUserAuthentication
        // The switch is a preference. The index it fills is the system's, and its results file has the class above.
        case .badges, .sensors, .reminder, .notifications, .alarms, .mascot, .liveActivity, .searchIndex: nil
        // A result's id and the time it was pinned. The system protects UserDefaults.
        case .pins: nil
        // A preference, as the switches above are.
        case .haptics, .window: nil
        // Dates and a count. The system protects UserDefaults.
        case .review: nil
        // A widget reads it on a locked device that was unlocked once since it started, so it cannot be closed to a locked
        // one. The words in it are hidden on the lock screen by the system, and the person can keep them out.
        case .glance: .completeUntilFirstUserAuthentication
        }
    }

    /// Whether a device backup carries it to a new device.
    var travelsInBackup: Bool {
        switch self {
        // The index's switch travels as a preference. On a new device the app fills the index again from the results.
        // The sync folder travels too, except its token: that file is marked out of backup, so a restored file opens
        // under a new writer.
        case .results, .sync, .answers, .badges, .sensors, .reminder, .notifications, .alarms, .mascot, .liveActivity: true
        case .searchIndex, .attachments: true
        // A restored device has the results the pins name, so they go together.
        case .pins: true
        // A preference, so it travels like the other settings.
        case .haptics, .window: true
        // A new device should not ask again for a version the person was already asked about.
        case .review: true
        // A copy the app writes again at launch from the results, which travel.
        case .articles, .glance: false
        // The files are marked out of backup. The switch and its date are preferences and travel.
        case .crashReports: false
        // The file is marked out of backup, so a restored backup cannot bring an older answer, or an earlier moment, back.
        // The new device asks the App Store and writes its own.
        case .purchases: false
        }
    }
}

nonisolated extension FileProtectionType {
    /// The option that gives a file this class as it is written.
    var writingOptions: Data.WritingOptions {
        switch self {
        case .complete: .completeFileProtection
        case .completeUnlessOpen: .completeFileProtectionUnlessOpen
        case .completeUntilFirstUserAuthentication: .completeFileProtectionUntilFirstUserAuthentication
        default: []
        }
    }
}

/// The folder and the preferences the stores are in. The app uses `standard`; a test gives its own.
nonisolated struct Storage: Sendable {
    var support: URL = .applicationSupportDirectory
    var suite: String?

    static let standard = Storage()

    var defaults: UserDefaults { suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard }

    func url(_ name: String) -> URL {
        support.appending(path: name)
    }

    /// Removes a store's files, its folder, and its keys. False when a file is still there.
    ///
    /// Crash reports have their own order, in `CrashReports.erase`, which keeps a record of what it
    /// could not delete.
    @discardableResult
    func erase(_ store: Store) -> Bool {
        for key in store.keys { defaults.removeObject(forKey: key) }
        return Self.remove(store.files.map(url) + (store.folder.map { [url($0)] } ?? []))
    }

    /// Removes each file that is there. False when one is still there.
    static func remove(_ files: [URL]) -> Bool {
        var removed = true
        for file in files {
            do {
                try FileManager.default.removeItem(at: file)
            } catch CocoaError.fileNoSuchFile {
                // Nothing was saved there.
            } catch {
                removed = false
                Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "storage")
                    .error("Remove saved file failed. \(error.localizedDescription, privacy: .private)")
            }
        }
        return removed
    }
}
