#if MODULE_APP_INTENTS
import SwiftUI

/// The one switch for Spotlight and Siri, in Settings. It starts off. The footer says what leaves the app when it
/// goes on, where it goes, and what removes it.
struct SearchIndexSection: View {
    @Environment(ResultsIndex.self) private var index: ResultsIndex?

    var body: some View {
        if let index {
            Section {
                Toggle("Find Results in Spotlight and Siri", isOn: Binding(get: { index.isOn }, set: { index.set($0) }))
                    .disabled(!index.isAvailable && !index.isOn)
                if let status = SearchIndexSection.status(for: index) {
                    Text(status)
                }
            } footer: {
                Text(Self.footer)
            }
        }
    }

    static let footer = LocalizedStringResource(
        "Turning this on adds the title and date of each result to the search index on this device, so Spotlight and Siri can find your results and use them in suggestions. Deleting a result, turning this off, or choosing Erase Everything removes it from the index."
    )

    /// What the person needs to know beyond the switch itself, or nil when there is nothing to add.
    static func status(for index: ResultsIndex) -> LocalizedStringResource? {
        switch index.phase {
        case .behind:
            return unconfirmedAdd
        case .leftover:
            return unconfirmedRemoval
        case .off, .adding, .current, .removing:
            return index.isAvailable || index.isOn ? nil : unavailable
        }
    }

    static let unconfirmedAdd = LocalizedStringResource("Spotlight has not confirmed your latest results. The app will try again.")
    static let unconfirmedRemoval = LocalizedStringResource("Spotlight has not confirmed that your results are gone. The app will try again.")
    static let unavailable: LocalizedStringResource = "Spotlight is not available on this device."
}
#endif
