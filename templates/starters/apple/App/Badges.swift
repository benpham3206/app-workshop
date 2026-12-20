#if MODULE_BADGES
import SwiftUI

/// A badge marks a result the person reached. It is earned once and never taken away.
///
/// A badge here is an award. It is not a status label and not the number on the app icon.
/// Replace `Badge.all` with the results that matter in your product. Keep an id once it
/// ships: the id is what is saved.
struct Badge: Identifiable, Sendable {
    let id: String
    let title: LocalizedStringResource
    let symbol: String
    /// How many finished results earn it.
    let goal: Int

    /// A badge for `goal` results, titled with the count. The catalog holds its singular and plural forms.
    init(id: String, results goal: Int, symbol: String) {
        self.init(id: id, title: LocalizedStringResource("\(goal) Results"), symbol: symbol, goal: goal)
    }

    init(id: String, title: LocalizedStringResource, symbol: String, goal: Int) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.goal = goal
    }

    static let all = [
        Badge(id: "first", title: "First Result", symbol: "flag.fill", goal: 1),
        Badge(id: "five", results: 5, symbol: "star.fill"),
        Badge(id: "twenty-five", results: 25, symbol: "trophy.fill"),
    ]
}

/// Which badges the person has earned, and how many results they have finished.
///
/// Kept in UserDefaults, so both survive a relaunch. Deleting a result takes nothing back.
@Observable
final class BadgeShelf {
    static let countKey = Store.Key.badgeCount
    static let earnedKey = Store.Key.badgesEarned

    private(set) var count: Int
    /// When each badge was earned, by badge id.
    private(set) var earned: [String: Date]
    /// The badge earned a moment ago, while the window says so.
    private(set) var newest: Badge?
    /// How many of this launch's results are counted already.
    private var counted = 0
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        count = defaults.integer(forKey: Self.countKey)
        let saved = defaults.dictionary(forKey: Self.earnedKey) as? [String: Double] ?? [:]
        earned = saved.mapValues(Date.init(timeIntervalSince1970:))
    }

    /// Counts the task's results up to `finished`. Every window watches the same task, and
    /// this counts each result once however many windows report it.
    func follow(finished: Int) {
        while counted < finished {
            counted += 1
            record()
        }
    }

    /// Counts one finished result. Returns the badges it earned, which is usually none.
    @discardableResult
    func record(at date: Date = .now) -> [Badge] {
        count += 1
        let new = Badge.all.filter { $0.goal <= count && earned[$0.id] == nil }
        for badge in new { earned[badge.id] = date }
        defaults.set(count, forKey: Self.countKey)
        defaults.set(earned.mapValues(\.timeIntervalSince1970), forKey: Self.earnedKey)
        if let last = new.last { newest = last }
        return new
    }

    /// Forgets every badge and the count. Results up to `finished` are not counted again, so one that
    /// finished while Erase Everything waited for it earns nothing afterwards.
    func erase(through finished: Int = 0) {
        counted = max(counted, finished)
        count = 0
        earned = [:]
        newest = nil
        defaults.removeObject(forKey: Self.countKey)
        defaults.removeObject(forKey: Self.earnedKey)
    }

    /// Call when the notice has been seen or has timed out.
    func clearNewest() {
        newest = nil
    }

    /// From 0 to 1: how far the person is toward a badge.
    func progress(toward badge: Badge) -> Double {
        min(1, Double(count) / Double(badge.goal))
    }
}

/// Every badge: the earned ones in color with their date, the rest with how far there is to go.
struct BadgesView: View {
    let shelf: BadgeShelf
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .title) private var column = 104.0

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: column), spacing: Theme.gap(16), alignment: .top)], spacing: Theme.gap(24)) {
                    ForEach(Badge.all) { badge in
                        BadgeCell(
                            badge: badge, earned: shelf.earned[badge.id],
                            count: shelf.count, progress: shelf.progress(toward: badge))
                    }
                }
                .padding()
            }
            .navigationTitle("Badges")
            .toolbar {
                // The shelf changes nothing, so the sheet has nothing to confirm. See the Close button in `AboutView.swift`.
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 300)
        #endif
    }
}

struct BadgeCell: View {
    let badge: Badge
    let earned: Date?
    let count: Int
    let progress: Double

    var body: some View {
        VStack(spacing: Theme.gap(8)) {
            Medallion(symbol: badge.symbol, isEarned: earned != nil, progress: progress)
            Text(badge.title)
                .themeFont(.subheadline, weight: .semibold)
                .multilineTextAlignment(.center)
            Group {
                if let earned {
                    Text(earned, format: .dateTime.day().month().year())
                } else {
                    Text("\(min(count, badge.goal)) of \(badge.goal)")
                }
            }
            .themeFont(.caption)
            .foregroundStyle(.secondary)
        }
        // VoiceOver reads one badge as one item: its title, then its date or its progress.
        .accessibilityElement(children: .combine)
    }
}

/// A badge's picture, built from flat layers the way an app icon is: a disc, an edge that
/// catches the light, and a symbol. An unearned badge shows its progress as a ring.
///
/// It uses no Liquid Glass. Apple keeps glass for controls and navigation, and a badge is content.
struct Medallion: View {
    let symbol: String
    let isEarned: Bool
    var progress = 1.0
    @ScaledMetric(relativeTo: .title) private var size = 72.0

    var body: some View {
        ZStack {
            Circle()
                .fill(isEarned ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(.quaternary))
            if isEarned {
                Circle()
                    .strokeBorder(.white.opacity(0.35), lineWidth: size / 24)
            } else {
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: size / 18, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(size / 36)
            }
            // Sized from the medallion, not from a font size, so the symbol stays inside the disc.
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .frame(width: size * 0.44, height: size * 0.44)
                .foregroundStyle(isEarned ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Adds badges to a window: the sheet that lists them, and a notice when one is earned.
    func badges(isPresented: Binding<Bool>) -> some View {
        modifier(BadgesPresenter(isPresented: isPresented))
    }
}

private struct BadgesPresenter: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(BadgeShelf.self) private var shelf
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented) { BadgesView(shelf: shelf) }
            .safeAreaInset(edge: .bottom) {
                if let badge = shelf.newest {
                    BadgeEarnedNotice(badge: badge) {
                        isPresented = true
                        shelf.clearNewest()
                    }
                    // The notice leaves without a tap, so it never has to be dismissed.
                    .task(id: badge.id) {
                        AccessibilityNotification.Announcement(String(localized: "Badge earned: \(String(localized: badge.title))")).post()
                        try? await Task.sleep(for: .seconds(5))
                        if !Task.isCancelled { shelf.clearNewest() }
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            // With Reduce Motion the notice fades where it is. It never arrives or leaves in one frame.
            .animation(Theme.animation(reduceMotion: reduceMotion), value: shelf.newest?.id)
    }
}

/// Says a badge was just earned and opens the badges. A control that floats above the content,
/// so it is Liquid Glass.
private struct BadgeEarnedNotice: View {
    let badge: Badge
    let show: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        button
            // Glass, and a solid fill in the text color with Increase Contrast, where the label takes the background.
            .themePrimaryButton(glass: true, highContrastTint: true)
            .buttonBorderShape(.capsule)
            .padding(.bottom, Theme.gap(8))
    }

    private var button: some View {
        Button(action: show) {
            if contrast == .increased {
                Label("Badge Earned: \(badge.title)", systemImage: badge.symbol)
                    .foregroundStyle(.background)
            } else {
                Label {
                    Text("Badge Earned: \(badge.title)").readableOnAccent()
                } icon: {
                    Image(systemName: badge.symbol)
                }
            }
        }
    }
}
#endif
