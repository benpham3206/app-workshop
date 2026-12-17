#if os(iOS)
import SwiftUI

@testable import {{TEST_HOST_NAME}}

/// One screen of the app, made the way the app makes it, for `make readings` to draw and read.
struct Screen {
    let name: String
    /// Whether the app shows it in a sheet. The system makes the grounds of a sheet lighter in dark.
    var isSheet = false
    /// Labels that say more than the words drawn, on purpose, such as a button that draws "Delete" and is named
    /// "Delete Morning Walk". Each must hold every word that is drawn.
    var saysMore: Set<String> = []
    let view: @MainActor () async -> AnyView

    init(_ name: String, isSheet: Bool = false, saysMore: Set<String> = [], @ViewBuilder _ view: @escaping @MainActor () async -> some View) {
        self.name = name
        self.isSheet = isSheet
        self.saysMore = saysMore
        self.view = { AnyView(await view()) }
    }
}

/// Every screen that `make readings` reads, in light and dark, at the default text size and at the largest, with
/// Increase Contrast on. Add a line for each screen you add, and one for each state of it that shows other words.
@MainActor
enum Screens {
    static var all: [Screen] {
        [
            Screen("the first screen") { RootView(task: FirstTask()).modifier(AppObjects()) },
            Screen("the first screen with results") { RootView(task: FirstTask(sampleEntries: entries)).modifier(AppObjects()) },
            Screen("the first screen at work") { RootView(task: await working()).modifier(AppObjects()) },
            Screen("Settings", isSheet: true) { AboutView().modifier(AppObjects()) },
        ] + more
    }

    private static var more: [Screen] {
        var found: [Screen] = []
        #if MODULE_BADGES
        found.append(Screen("Badges", isSheet: true) { BadgesView(shelf: BadgeShelf()).modifier(AppObjects()) })
        #endif
        #if MODULE_FIRST_RUN
        found += FirstRunQuestion.all.indices.map { index in
            Screen("first-run question \(index + 1)") { FirstRunView(firstRun: SampleAnswers.firstRun(at: index)).modifier(AppObjects()) }
        }
        #endif
        return found
    }

    static var entries: [Entry] {
        let date = Date(timeIntervalSince1970: 1_766_000_000)
        return [Entry(title: "Morning walk", created: date), Entry(title: "Evening walk", created: date.addingTimeInterval(-120))]
    }

    /// A task that has been at work long enough for its row to show.
    private static func working() async -> FirstTask {
        let task = FirstTask(patience: .zero) {
            try await Task.sleep(for: .seconds(600))
            return ""
        }
        task.start()
        await task.patienceTimer?.value
        return task
    }
}

/// The objects the app puts in the environment of its root view, each holding nothing yet.
private struct AppObjects: ViewModifier {
    func body(content: Content) -> some View {
        content
            .appTypography()
            .environment(FirstTask())
            #if SENSORS
        .environment(SensorSwitches())
            #endif
            #if MODULE_BADGES
        .environment(BadgeShelf())
        #endif
        #if MODULE_FIRST_RUN
        .environment(SampleAnswers.firstRun(at: FirstRunQuestion.all.count))
        #endif
        #if MODULE_APP_INTENTS
        .environment(ResultsIndex())
        #endif
    }
}
#endif
