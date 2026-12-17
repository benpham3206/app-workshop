#if MODULE_REVIEW
#if !os(watchOS)
import StoreKit
import SwiftUI

/// When the app asks for an App Store rating: after a result the person reached, once the screen has settled.
///
/// Apple's Ratings and reviews page (Human Interface Guidelines, read 2026-12-16) says "Ask for a rating only after people
/// have demonstrated engagement with your app or game", "Avoid asking for a rating on first launch or during onboarding",
/// and "Avoid interrupting people while they're performing a task". The system decides whether a prompt appears, and shows
/// one at most three times a year, so the app never says that it asked and never offers anything for a rating.
nonisolated struct ReviewRule: Equatable, Sendable {
    /// The result that counts as engagement when the app has no badges.
    static let results = 5
    /// No ask in a person's first days with the app.
    static let firstDays = 3.0
    /// Days between asks. Apple says "Consider allowing at least a week or two between requests"; the starter waits longer.
    static let gapDays = 120.0

    var firstSeen: Date?
    var lastAsked: Date?
    var lastVersion: String?
    /// Results the person reached with this app.
    var reached = 0

    /// Whether this moment may ask: a new badge, or enough results, and never twice for one version.
    func asks(now: Date, version: String, newBadge: Bool) -> Bool {
        guard let firstSeen, now.timeIntervalSince(firstSeen) >= Self.firstDays * 86_400 else { return false }
        guard lastVersion != version else { return false }
        if let lastAsked, now.timeIntervalSince(lastAsked) < Self.gapDays * 86_400 { return false }
        return newBadge || reached >= Self.results
    }

    mutating func asked(now: Date, version: String) {
        lastAsked = now
        lastVersion = version
    }
}

extension ReviewRule {
    /// The record in the app's one store, `Store.review`.
    init(defaults: UserDefaults) {
        firstSeen = defaults.object(forKey: Store.Key.reviewFirstSeen) as? Date
        lastAsked = defaults.object(forKey: Store.Key.reviewLastAsked) as? Date
        lastVersion = defaults.string(forKey: Store.Key.reviewLastVersion)
        reached = defaults.integer(forKey: Store.Key.reviewReached)
    }

    func write(to defaults: UserDefaults) {
        defaults.set(firstSeen, forKey: Store.Key.reviewFirstSeen)
        defaults.set(lastAsked, forKey: Store.Key.reviewLastAsked)
        defaults.set(lastVersion, forKey: Store.Key.reviewLastVersion)
        defaults.set(reached, forKey: Store.Key.reviewReached)
    }
}

/// The builder's App Store id, the number in the product page's address. With it, Settings shows Rate This App.
enum ReviewLink {
    static let appStoreID: String? = nil

    /// Apple's page for `RequestReviewAction` (read 2026-12-16): "you may include a persistent link to your App Store
    /// product page in your app's settings", with `action=write-review` to open the page where people write one.
    static var url: URL? { appStoreID.flatMap { URL(string: "https://apps.apple.com/app/id\($0)?action=write-review") } }
}

/// Rate This App in Settings, when the builder has an App Store id.
struct ReviewSection: View {
    var body: some View {
        if let url = ReviewLink.url {
            Section {
                Link(destination: url) {
                    Label("Rate This App", systemImage: "star")
                }
            }
        }
    }
}

extension View {
    /// Asks at a result the person reached, after the screen settles, when `quiet` says nothing is under way: no sheet,
    /// no menu, no failure, and no work running. A moment that comes while it is not quiet waits for it.
    func asksForReview(finished: Int, badges: Int, quiet: Bool) -> some View {
        modifier(AsksForReview(finished: finished, badges: badges, quiet: quiet))
    }
}

private struct AsksForReview: ViewModifier {
    let finished: Int
    let badges: Int
    let quiet: Bool
    @State private var due: Bool?
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase

    private var ready: Bool { due != nil && quiet && scenePhase == .active }

    func body(content: Content) -> some View {
        content
            .onAppear {
                var rule = ReviewRule(defaults: Storage.standard.defaults)
                guard rule.firstSeen == nil else { return }
                rule.firstSeen = .now
                rule.write(to: Storage.standard.defaults)
            }
            .onChange(of: finished) { old, new in
                guard new > old else { return }
                var rule = ReviewRule(defaults: Storage.standard.defaults)
                rule.reached += new - old
                rule.write(to: Storage.standard.defaults)
                settle(newBadge: false)
            }
            .onChange(of: badges) { old, new in
                if new > old { settle(newBadge: true) }
            }
            .onChange(of: ready) { _, ready in
                guard ready, let newBadge = due else { return }
                due = nil
                var rule = ReviewRule(defaults: Storage.standard.defaults)
                guard rule.asks(now: .now, version: Product.version, newBadge: newBadge) else { return }
                rule.asked(now: .now, version: Product.version)
                rule.write(to: Storage.standard.defaults)
                requestReview()
            }
    }

    /// The result's own feedback plays first. The ask comes two seconds later, once the screen has settled.
    private func settle(newBadge: Bool) {
        Task {
            try? await Task.sleep(for: .seconds(2))
            due = (due ?? false) || newBadge
        }
    }
}
#endif
#endif
