import SwiftUI

/// The app's one window on iPhone, iPad, and Mac: a list of results beside the selected one.
///
/// `NavigationSplitView` does the adapting. In a regular width (iPad, Mac, the inner display of
/// iPhone Duo) it shows both columns. In a compact width (iPhone, the outer display of iPhone
/// Duo, a narrow iPad window) it collapses to one column and pushes the detail. No code here
/// reads a device name or a screen size.
struct RootView: View {
    let task: FirstTask
    /// Each window keeps its own selection.
    @State private var selection: Entry.ID?
    /// What the person typed in the search field. It lives in this view and nowhere else: nothing logs it,
    /// saves it, or shows it again after a relaunch, so the app keeps no search history.
    @State private var query: String
    @State private var showsSettings = false
    #if MODULE_BADGES
    @State private var showsBadges = false
    #endif
    #if MODULE_APP_INTENTS
    @Environment(Opening.self) private var opening: Opening?
    #endif
    @Environment(\.undoManager) private var undoManager
    @Environment(\.dynamicTypeSize) private var textSize

    /// A large navigation title stays on one line, so a long name is cut at the largest text sizes.
    /// Apple's Settings moves its titles into the list at those sizes, where they wrap, and so does this.
    private var wrapsTitle: Bool { textSize.isAccessibilitySize }

    private var showsEmpty: Bool { task.entries.isEmpty && !task.isSlow }

    /// The results the search field leaves in the list.
    private var shown: [Entry] { task.entries.matching(query) }

    /// Something is typed that no result matches. The first-run empty view stands in while there are no results at all.
    private var hasNoMatch: Bool { !showsEmpty && task.entries.searchState(for: query) == .noMatch }

    /// `query` is for a test or a preview that draws the list with something typed.
    init(task: FirstTask, query: String = "") {
        self.task = task
        _query = State(initialValue: query)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                if wrapsTitle {
                    Text(Product.name)
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .selectionDisabled()
                }
                if task.save == .owed {
                    UnsavedRow(task: task)
                        .selectionDisabled()
                }
                if task.isSlow { WorkingRow(stop: task.cancel) }
                if wrapsTitle && showsEmpty {
                    // The title is a row at these sizes, so each message follows it in the list. An overlay would be
                    // centered over the title and, with text this large, draw on top of it.
                    EmptyEntries(task: task)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .selectionDisabled()
                }
                if wrapsTitle && hasNoMatch {
                    ContentUnavailableView.search(text: query)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .selectionDisabled()
                }
                ForEach(shown) { entry in
                    EntryRow(entry: entry)
                }
                .onDelete { offsets in
                    task.entries.shown(at: offsets, matching: query).forEach(delete)
                }
            }
            .overlay {
                // At the largest text sizes each of these is a row in the list instead (see above).
                if showsEmpty && !wrapsTitle {
                    EmptyEntries(task: task)
                } else if hasNoMatch && !wrapsTitle {
                    // The system's own view for a search with no match, which says what was typed.
                    ContentUnavailableView.search(text: query)
                }
            }
            // The field filters the list in place, as the iOS Music app's does. Apple's Searching page, read
            // 2026-12-14, asks for one searchable place and for a placeholder that says what is searched.
            .searchable(text: $query, prompt: "Search Results")
            .animation(.default, value: task.entries)
            .navigationTitle(wrapsTitle ? "" : Product.name)
            #if !os(macOS)
            .navigationBarTitleDisplayMode(wrapsTitle ? .inline : .automatic)
            .toolbar { toolbar }
            #endif
        } detail: {
            if let entry = task.entry(selection) {
                EntryDetail(entry: entry) { delete(entry) }
            } else {
                #if MODULE_MASCOT
                ContentUnavailableView {
                    Label {
                        Text("No Result Selected")
                    } icon: {
                        TaskPicture(task: task, symbol: "sidebar.left")
                    }
                }
                #else
                ContentUnavailableView("No Result Selected", systemImage: "sidebar.left")
                #endif
            }
        }
        .failureAlert(for: task)
        .resultFeedback(for: task)
        // Undo brings a result back under a new id, so the selection follows it.
        .onChange(of: task.restoration) { _, restoration in
            selection = restoration?.following(selection) ?? selection
        }
        #if MODULE_APP_INTENTS
        // A result opened from Spotlight, Siri, or a shortcut is shown even when the search field would hide it.
        .onChange(of: opening?.request, initial: true) { _, _ in
            guard let id = opening?.take() else { return }
            query = ""
            selection = id
        }
        #endif
        #if MODULE_BADGES
        .badges(isPresented: $showsBadges)
        #endif
        #if os(macOS)
        // A Mac sidebar's share of the toolbar is as narrow as the sidebar, and an item that
        // does not fit goes to the overflow menu. The window's actions sit beside the detail.
        .toolbar { toolbar }
        #else
        .sheet(isPresented: $showsSettings) {
            // A few settings fill half a screen. The sheet opens at that height and grows when dragged,
            // so a short list does not sit over an empty page.
            AboutView().presentationDetents([.medium, .large])
        }
        #endif
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                task.start()
            } label: {
                Label("Start", systemImage: "plus")
            }
            .disabled(!task.canStart)
        }
        #if MODULE_BADGES
        // Badges keeps its own button. As the only secondary action it would sit alone in a More
        // menu, which costs a tap and hides its name.
        ToolbarItem(placement: .automatic) {
            Button {
                showsBadges = true
            } label: {
                Label("Badges", systemImage: "rosette")
            }
        }
        #endif
        #if !os(macOS)
        // Settings keeps its own button and never moves into an overflow menu, so a person can
        // see where the settings are and what the button opens. On Mac they are the Settings
        // window in the app menu; see `AppMain.swift`.
        ToolbarItem(placement: .topBarLeading) {
            Button {
                showsSettings = true
            } label: {
                Label(Product.settingsEntry.title, systemImage: Product.settingsEntry.symbol)
            }
        }
        #endif
    }

    private func delete(_ entry: Entry) {
        task.remove(entry, undo: undoManager)
    }
}

#Preview {
    RootView(task: FirstTask())
        #if MODULE_BADGES
    .environment(BadgeShelf())
        #endif
}
