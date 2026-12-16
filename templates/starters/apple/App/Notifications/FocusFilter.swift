#if MODULE_NOTIFICATIONS
import AppIntents
import UserNotifications

/// A Focus filter: in a Focus, the person says whether this app's notifications about results may come through.
///
/// A person adds it in Settings under Focus, then Add Filter. Every notification about a result carries
/// `NoticeContent.resultsFilter` in `filterCriteria`, and the reminders carry `reminders`. The predicate below lets only the
/// reminders through when results are off. Apple's `FocusFilterAppContext` takes the predicate, and which notifications
/// the system matches with it on a device is not confirmed.
struct ResultsFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Results in This Focus"
    static let description = IntentDescription("Chooses whether notifications about results reach you in a Focus.")

    @Parameter(title: "Show Results", default: true) var showsResults: Bool

    var displayRepresentation: DisplayRepresentation {
        let shown: LocalizedStringResource = "Results shown"
        let hidden: LocalizedStringResource = "Results hidden"
        return DisplayRepresentation(title: showsResults ? shown : hidden)
    }

    var appContext: FocusFilterAppContext {
        FocusFilterAppContext(
            notificationFilterPredicate: showsResults ? nil : NSPredicate(format: "SELF == %@", NoticeContent.remindersFilter))
    }

    func perform() async throws -> some IntentResult { .result() }
}
#endif
