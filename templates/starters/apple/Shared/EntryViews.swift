import SwiftUI

// The pieces every platform shows the same way. Each root view (App/RootView.swift,
// Watch/WatchRootView.swift) places them in that platform's own navigation.
//
// System controls, text styles, and symbols support Dynamic Type, Dark Mode, right-to-left layout, and VoiceOver.
// The primary action adjusts its style for Increase Contrast.

/// One row of the results list.
struct EntryRow: View {
    let entry: Entry
    var themedSurface = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        switch rows {
        case .card:
            VStack(alignment: .leading, spacing: Theme.spacing / 4) {
                title(.headline)
                time(.subheadline)
            }
        case .ruled:
            VStack(alignment: .leading, spacing: Theme.spacing / 4) {
                time(.footnote)
                title(.title3)
            }
        case .ledger:
            HStack(alignment: .firstTextBaseline, spacing: Theme.gap(12)) {
                time(.footnote)
                    .monospacedDigit()
                    .fixedSize()
                title(.headline)
            }
        case .tile:
            VStack(alignment: .leading, spacing: Theme.spacing) {
                title(.title3)
                Spacer(minLength: 0)
                time(.footnote)
            }
        }
    }

    /// A watch is narrow, and two columns do not fit the largest text sizes.
    private var rows: Theme.Rows {
        #if os(watchOS)
        .card
        #else
        Product.themeRows == .ledger && textSize.isAccessibilitySize ? .card : Product.themeRows
        #endif
    }

    private func title(_ style: Font.TextStyle) -> some View {
        Text(entry.title)
            .themeFont(style, weight: .semibold)
            .multilineTextAlignment(.leading)
    }

    private func time(_ style: Font.TextStyle) -> some View {
        Text(entry.created, format: .dateTime.hour().minute().second())
            .themeFont(style)
            .foregroundStyle(themedSurface ? ThemeColor.quiet : ThemeColor.systemQuiet)
    }
}

/// The row that holds a result's place once the work has run longer than a blink. The result
/// arrives where this row was. The person can stop the work from the same row.
struct WorkingRow: View {
    let stop: () -> Void

    var body: some View {
        LabeledContent {
            // Borderless, so a tap stops the work instead of selecting the row.
            Button("Stop", action: stop)
                .themeRowButton()
        } label: {
            Label {
                Text("Working")
            } icon: {
                // Apple Watch gets a still symbol: a spinner there keeps people looking at their wrist.
                #if os(watchOS)
                Image(systemName: "hourglass")
                #else
                ThemeLoading()
                #endif
            }
            // In a row of a list the hierarchical `.secondary` reads 4.0 to 1 with Increase Contrast on (2026-12-15).
            .foregroundStyle(Color.secondary)
        }
    }
}

/// What the list shows when it has no results to show: what is missing, and the one action that
/// fixes it.
struct EmptyEntries: View {
    let task: FirstTask
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        switch task.stored {
        case .readable:
            none
        case .newer:
            ContentUnavailableView {
                Label("Update to See Your Results", systemImage: "arrow.down.circle")
            } description: {
                Text("They are safe on this device. A newer version of \(Product.name) saved them.")
            }
        case .locked:
            ContentUnavailableView {
                Label("Unlock to See Your Results", systemImage: "lock")
            } description: {
                Text("They are safe on this device.")
            }
        }
    }

    private var none: some View {
        ContentUnavailableView {
            Label {
                if Product.themeButton == .native {
                    Text("No Results Yet").clearsMaterial()
                } else {
                    Text("No Results Yet").themeFont(.title2, weight: .bold).foregroundStyle(ThemeColor.text).clearsMaterial()
                }
            } icon: {
                #if MODULE_MASCOT
                TaskPicture(task: task, symbol: "tray")
                    .clearsMaterial()
                #else
                // The title says what is missing. VoiceOver would read this symbol as "Inbox".
                Image(systemName: "tray")
                    .accessibilityHidden(true)
                    .clearsMaterial()
                #endif
            }
        } description: {
            if Product.themeButton == .native {
                Text("Start the first task to see its result here.").clearsMaterial()
            } else {
                Text("Start the first task to see its result here.").themeFont(.callout).foregroundStyle(ThemeColor.quiet)
                    .clearsMaterial()
            }
        } actions: {
            // The one prominent button on the screen is the action a person most likely wants.
            Button {
                task.start()
            } label: {
                if contrast == .increased && Product.themeButton == .native {
                    Text("Start").foregroundStyle(.background)
                } else {
                    Text("Start").readableOnAccent()
                }
            }
            .themePrimaryButton(highContrastTint: true)
            .controlSize(.large)
            .clearsMaterial()
        }
    }
}

/// The row at the top of the list while a change could not be saved: it says so in place, with no alert, and offers to
/// try again. It goes when the save works. Its words are the ones a person can act on, and not an error's.
struct UnsavedRow: View {
    let task: FirstTask

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap(8)) {
            Text("Your latest changes are not saved yet. If this device is full, make some room and try again.")
                .themeFont(.subheadline)
                .foregroundStyle(Color.secondary)
            // Borderless, so a tap tries again instead of selecting the row.
            Button("Try Again") { task.trySavingAgain() }
                .themeRowButton()
        }
        .accessibilityElement(children: .contain)
    }
}

/// One result, in full. `more` is what the app's features add under it.
struct EntryDetail<More: View>: View {
    let entry: Entry
    let delete: () -> Void
    @ViewBuilder let more: More

    var body: some View {
        Group {
            if Theme.drawsPage {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.spacing) {
                        EntryHeading(entry: entry)
                        more
                    }
                    .padding(Theme.inset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(ThemeColor.text)
                }
                .background(ThemeColor.page)
            } else {
                fields
            }
        }
        .navigationTitle(entry.title)
        .toolbar { deleteAction }
    }

    private var fields: some View {
        Form {
            LabeledContent("Result", value: entry.title)
            LabeledContent("Created") {
                Text(entry.created, format: .dateTime)
            }
            more
        }
        .formStyle(.grouped)
    }

    private var deleteAction: some ToolbarContent {
        // A toolbar item has a title and a symbol. iPhone Duo shows the symbol when bars
        // stand on the side and the title in the overflow menu.
        ToolbarItem(placement: .destructiveAction) {
            Button(role: .destructive, action: delete) {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}

/// The title and date at the top of a result's page, set the way its row is.
private struct EntryHeading: View {
    let entry: Entry

    var body: some View {
        #if os(watchOS)
        plain
        #else
        switch Product.themeRows {
        case .card:
            plain
                .foregroundStyle(OnAccent())
                .padding(Theme.inset)
                .frame(maxWidth: .infinity, minHeight: Theme.target * 4, alignment: .bottomLeading)
                .background(ThemeColor.accent, in: Theme.shape)
        case .ruled:
            VStack(alignment: .leading, spacing: Theme.spacing / 2) {
                date(.dateTime.weekday(.wide).month(.wide).day().hour().minute())
                    .foregroundStyle(ThemeColor.quiet)
                title(.largeTitle)
                ThemeRule()
                    .padding(.top, Theme.spacing / 2)
            }
        case .ledger:
            VStack(alignment: .leading, spacing: Theme.spacing) {
                title(.title)
                ThemeRule(heavy: true)
                field("Date", .dateTime.month().day().year())
                ThemeRule()
                field("Time", .dateTime.hour().minute().second())
                ThemeRule()
            }
        case .tile:
            VStack(alignment: .leading, spacing: Theme.spacing) {
                ThemeRule(heavy: true)
                title(.largeTitle)
                    .padding(.bottom, Theme.spacing * 2)
                ThemeRule()
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.created, format: .dateTime.month(.wide).day().year())
                    Spacer()
                    Text(entry.created, format: .dateTime.hour().minute())
                }
                .themeFont(.footnote)
                .foregroundStyle(ThemeColor.quiet)
            }
        }
        #endif
    }

    private var plain: some View {
        VStack(alignment: .leading, spacing: Theme.spacing / 2) {
            title(.largeTitle)
            date(.dateTime)
        }
    }

    private func title(_ style: Font.TextStyle) -> some View {
        Text(entry.title)
            .themeFont(style, weight: .bold)
            .accessibilityAddTraits(.isHeader)
    }

    private func date(_ format: Date.FormatStyle) -> some View {
        Text(entry.created, format: format)
            .themeFont(.subheadline)
    }

    private func field(_ name: LocalizedStringKey, _ format: Date.FormatStyle) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(ThemeColor.quiet)
            Spacer()
            Text(entry.created, format: format).monospacedDigit()
        }
        .themeFont(.callout)
        .accessibilityElement(children: .combine)
    }
}

/// A line between parts of a page: a hairline in the line color, or a heavy rule in the text color.
struct ThemeRule: View {
    var heavy = false

    var body: some View {
        Rectangle()
            .fill(heavy ? ThemeColor.text : ThemeColor.line)
            .frame(height: heavy ? 2 : 1)
            .accessibilityHidden(true)
    }
}

extension EntryDetail where More == EmptyView {
    init(entry: Entry, delete: @escaping () -> Void) {
        self.init(entry: entry, delete: delete) {}
    }
}

extension View {
    /// A haptic for the two results a person cares about: the work landed, or it failed. Each
    /// plays on the frame the screen changes. Elsewhere the starter plays one only where a person
    /// would miss the change: the timer screen and the voice recorder. Apple's Playing haptics page
    /// (read 2026-12-15) says "Avoid overusing haptics" and
    /// that the best haptic is one "people may not be conscious of, but miss when it's turned off".
    /// A list, a toolbar button, a sheet, and a swipe already have the system's own feel. Add a
    /// haptic only where a change on screen would be missed without one.
    func resultFeedback(for task: FirstTask) -> some View {
        #if MODULE_HAPTICS
        // The haptics module's strength setting, which can turn both off.
        haptic(.succeeded, trigger: task.finished)
            .haptic(.failed, trigger: task.phase) { _, phase in phase == .failed }
        #else
        sensoryFeedback(.success, trigger: task.finished) { _, _ in Product.themeHaptics != .off }
            .sensoryFeedback(.error, trigger: task.phase) { _, phase in Product.themeHaptics != .off && phase == .failed }
        #endif
    }

    /// Shows a failed task's message with a way to try again. Closing it returns the task to idle.
    func failureAlert(for task: FirstTask) -> some View {
        alert(
            "That Did Not Work",
            isPresented: Binding(
                get: { task.phase == .failed },
                set: { if !$0 { task.dismissFailure() } }
            )
        ) {
            Button("Try Again") { task.start() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(task.failure)
        }
    }
}
