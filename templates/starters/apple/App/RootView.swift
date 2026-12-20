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
    #if os(macOS)
    @FocusState private var searchIsFocused: Bool
    #endif
    #if MODULE_BADGES
    @State private var showsBadges = false
    #endif
    #if MODULE_INTELLIGENCE
    /// Each window writes its own suggestion.
    @State private var intelligence = Intelligence()
    #endif
    #if MODULE_PINS
    @Environment(PinShelf.self) private var pins: PinShelf?
    #endif
    #if MODULE_APP_INTENTS
    @Environment(Opening.self) private var opening: Opening?
    #endif
    @Environment(\.undoManager) private var undoManager
    @Environment(\.dynamicTypeSize) private var textSize
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var pull = ListPull()
    @State private var menuOpen = false
    #endif
    #if MODULE_ARTICLES && os(iOS)
    @State private var showsArticles = false
    #endif

    /// A large navigation title stays on one line, so a long name is cut at the largest text sizes.
    /// Apple's Settings moves its titles into the list at those sizes, where they wrap, and so does this.
    private var wrapsTitle: Bool { textSize.isAccessibilitySize }

    /// What the task has to say before its results: changes that are not saved yet, or work that takes a while.
    private var hasTaskRows: Bool { task.save == .owed || task.isSlow }

    /// Whether the message that stands in for the list, which is the empty state or the search that matches nothing,
    /// is drawn in a view that scrolls, under the title at the largest text sizes and under what the task has to say.
    /// Centered over the list it would cover them: both are tall at those sizes, and a phone on its side is short.
    /// In a row of the list the system's message view reported frames that lay over other text, and the audit named no
    /// element for three of its texts (2026-12-15, iOS 27.2). Outside the list the audit reports nothing on it.
    private var messageReplacesList: Bool { (wrapsTitle || hasTaskRows) && (showsEmpty || hasNoMatch) }

    private var showsEmpty: Bool { task.entries.isEmpty && !task.isSlow }

    /// Whether the empty message stands in the detail instead of over the list. Only on Mac, where the list is a sidebar.
    private var emptyShowsInDetail: Bool {
        #if os(macOS)
        !Theme.drawsPage
        #else
        false
        #endif
    }

    /// The results in the order the list shows them, before the search field leaves some out. The list and a delete
    /// read this one order, so a swipe on a row removes the result that row shows.
    private var ordered: [Entry] {
        #if MODULE_PINS
        pins?.ordered(task.entries) ?? task.entries
        #else
        task.entries
        #endif
    }

    /// The results the search field leaves in the list.
    private var shown: [Entry] { ordered.matching(query) }

    /// Something is typed that no result matches. The first-run empty view stands in while there are no results at all.
    private var hasNoMatch: Bool { !showsEmpty && task.entries.searchState(for: query) == .noMatch }

    /// `query` is for a test or a preview that draws the list with something typed.
    init(task: FirstTask, query: String = "") {
        self.task = task
        _query = State(initialValue: query)
    }

    var body: some View {
        #if os(iOS)
        SideMenuHost(isOpen: $menuOpen, mayOpen: menuMayOpen) {
            layout
        } menu: {
            menuRows
        } footer: {
            SideMenuRow(title: "Settings", systemImage: "gearshape") {
                menuOpen = false
                showsSettings = true
            }
        }
        #else
        // Small enough for half of a laptop's screen, and large enough for the list beside a result.
        layout
            .frame(minWidth: 640, minHeight: 400)
        #endif
    }

    /// An app with three lines in its toolbar gets the side menu on an iPhone. One with the gear keeps the settings sheet.
    private var usesSideMenu: Bool {
        #if os(iOS)
        (Product.themeLayout == .sidebar || (Product.themeLayout == .split && Product.settingsEntry == .lines))
            && widthClass == .compact
        #else
        false
        #endif
    }

    #if os(iOS)

    /// Never over a result's page, where the edge swipe goes back, while a search is typed, or while a sheet is up.
    private var menuMayOpen: Bool {
        usesSideMenu && selection == nil && query.isEmpty && !showsSettings && !otherSheetUp
    }

    private var otherSheetUp: Bool {
        #if MODULE_BADGES && MODULE_ARTICLES
        showsBadges || showsArticles
        #elseif MODULE_BADGES
        showsBadges
        #elseif MODULE_ARTICLES
        showsArticles
        #else
        false
        #endif
    }

    /// The app's places. A place that opens a sheet opens it as the menu closes, in one motion.
    @ViewBuilder
    private var menuRows: some View {
        SideMenuRow(title: "Results", systemImage: "list.bullet", isCurrent: true) { menuOpen = false }
        #if MODULE_BADGES
        SideMenuRow(title: "Badges", systemImage: "rosette") {
            menuOpen = false
            showsBadges = true
        }
        #endif
        #if MODULE_ARTICLES
        SideMenuRow(title: "Articles", systemImage: "book") {
            menuOpen = false
            showsArticles = true
        }
        #endif
    }
    #endif

    #if MODULE_REVIEW
    #if MODULE_BADGES
    @Environment(BadgeShelf.self) private var badgeShelf: BadgeShelf?
    private var earnedBadges: Int { badgeShelf?.earned.count ?? 0 }
    #else
    private var earnedBadges: Int { 0 }
    #endif

    /// A rating request waits until nothing is under way: no sheet, no side menu, no failure, and no work running.
    private var reviewMayAsk: Bool { !showsSettings && !reviewCovered && task.phase == .idle && !task.isSlow }

    private var reviewCovered: Bool {
        #if os(iOS)
        menuOpen || otherSheetUp
        #elseif MODULE_BADGES
        showsBadges
        #else
        false
        #endif
    }
    #endif

    @ViewBuilder
    private var layout: some View {
        switch Product.themeLayout {
        case .split, .sidebar:
            taskPresentation
        case .tabs:
            #if os(macOS)
            // A Mac app's settings are its Settings window, so a tab for them would be a second way to the same place.
            taskPresentation
            #else
            TabView {
                Tab("Results", systemImage: "list.bullet") { taskPresentation }
                Tab("Settings", systemImage: "gearshape") { ThemeSettings() }
            }
            #endif
        case .canvas, .feed:
            taskPresentation
        }
    }

    @ViewBuilder
    private var navigation: some View {
        if Theme.drawsPage {
            NavigationStack {
                collection
                    .navigationDestination(
                        // Open while the selected result exists, so deleting it goes back to the page.
                        isPresented: Binding(
                            get: { task.entry(selection) != nil },
                            set: { if !$0 { selection = nil } }
                        )
                    ) { detail }
            }
            #if os(macOS)
            // The Delete key and Edit > Delete remove the open result.
            .onDeleteCommand(perform: deleteSelected)
            #endif
        } else {
            NavigationSplitView {
                results
                    #if os(macOS)
                // Wide enough that a title and the empty message do not wrap word by word.
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 400)
                    #endif
            } detail: {
                detail
            }
        }
    }

    private var results: some View {
        List(selection: $selection) {
            Section {
                if !messageReplacesList {
                    if wrapsTitle {
                        ProductTitle()
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .selectionDisabled()
                    }
                    taskRows
                        .selectionDisabled()
                }
                ForEach(shown) { entry in
                    EntryRow(entry: entry)
                        #if MODULE_PINS
                    .pinnable(entry) { delete(entry) }
                        #else
                    .contextMenu {
                        Button("Delete", systemImage: "trash", role: .destructive) { delete(entry) }
                    }
                        #endif
                        .listRowBackground(background(of: entry))
                }
                .onDelete { offsets in
                    ordered.shown(at: offsets, matching: query).forEach(delete)
                }
            } footer: {
                // A list drops a section with nothing in it, and then has no row to move. Without this footer the
                // last result was gone in one frame, where every other one slides out (2026-12-15, iPadOS 27.2).
                Color.clear.frame(height: 1).accessibilityHidden(true)
            }
        }
        #if os(macOS)
        // The Delete key and Edit > Delete remove the selected result.
        .onDeleteCommand(perform: deleteSelected)
        #endif
        .overlay {
            if (showsEmpty && !emptyShowsInDetail) || hasNoMatch {
                // Behind the message and not inside its pull, and plain where the message scrolls.
                #if os(iOS)
                message.moves(with: pull)
                    .materialBackground(!messageReplacesList)
                #else
                message
                    .materialBackground(!messageReplacesList)
                #endif
            }
        }
        // The field filters the list in place, as the iOS Music app's does. Apple's Searching page, read
        // 2026-12-14, asks for one searchable place and for a placeholder that says what is searched.
        .searchable(text: $query, prompt: "Search Results")
        #if os(macOS)
        .findsResults(focus: $searchIsFocused)
        #endif
        .phaseMotion(value: task.entries)
        .phaseMotion(value: task.isSlow)
        .phaseMotion(value: task.save)
        #if os(iOS)
        // The system draws the spinner, moves the list down under it, and plays its own haptic when the pull counts.
        .refreshable { await pull.refresh { await task.refresh() } }
        .reportsPull(to: pull)
        #endif
        #if MODULE_PINS
        .animatingPins()
        #endif
        .navigationTitle(wrapsTitle ? "" : Product.name)
        #if !os(macOS)
        .navigationBarTitleDisplayMode(wrapsTitle ? .inline : .automatic)
        .toolbar { toolbar }
        #endif
    }

    var collection: some View {
        ThemeCollection(
            entries: shown, canStart: task.canStart, select: { selection = $0.id }, delete: delete
        ) {
            taskRows
            if showsEmpty {
                messageView
                    .materialBackground()
                    .frame(minHeight: 260)
            } else if hasNoMatch {
                messageView
            }
        } start: {
            task.start()
        }
        #if os(macOS)
        // Menu commands reach a window through the view that has focus. Cards are buttons, which a Mac leaves out of
        // focus unless Full Keyboard Access is on, so the page itself takes focus. Each card still shows its own.
        .focusable()
        .focusEffectDisabled()  // allow focus-hidden: a ring around the whole page marks nothing a person can act on
        #endif
        .searchable(text: $query, prompt: "Search Results")
        #if os(macOS)
        .findsResults(focus: $searchIsFocused)
        #endif
        .phaseMotion(value: task.entries)
        .phaseMotion(value: task.isSlow)
        .phaseMotion(value: task.save)
        #if os(iOS)
        .refreshable { await pull.refresh { await task.refresh() } }
        .reportsPull(to: pull)
        #endif
        #if !os(macOS)
        .toolbar { toolbar }
        #endif
    }

    @ViewBuilder
    private var detail: some View {
        if let entry = task.entry(selection) {
            EntryDetail(entry: entry) {
                delete(entry)
            } more: {
                #if MODULE_ATTACHMENTS
                AttachmentsSection(entry: entry.id)
                #endif
            }
            #if MODULE_INTELLIGENCE
            .suggestsTitle(of: entry, in: task, using: intelligence)
            #endif
            #if MODULE_PINS
            .pinButton(for: entry)
            #endif
            .showingTheWindow()
        } else if emptyShowsInDetail && showsEmpty {
            // On a Mac the list is a narrow sidebar, so the message and its Start button take the wide side.
            EmptyEntries(task: task)
                .materialBackground()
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

    private var taskPresentation: some View {
        navigation
            .failureAlert(for: task)
            .resultFeedback(for: task)
            #if MODULE_REVIEW
        .asksForReview(finished: task.finished, badges: earnedBadges, quiet: reviewMayAsk)
            #endif
            #if MODULE_NOTIFICATIONS
        .notifies(task: task, selection: $selection, query: $query)
        #endif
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
        #if MODULE_INTELLIGENCE
        .suggestions(from: intelligence, task: task)
        #endif
        #if os(macOS)
        // A Mac sidebar's share of the toolbar is as narrow as the sidebar, and an item that
        // does not fit goes to the overflow menu. The window's actions sit beside the detail.
        .toolbar { toolbar }
        #else
        .sheet(isPresented: $showsSettings) {
            // A few settings fill half a screen. The sheet opens at that height and grows when dragged,
            // so a short list does not sit over an empty page.
            AboutView(title: usesSideMenu || Product.themeLayout == .sidebar ? "Settings" : Product.settingsEntry.title)
            .presentationDetents([.medium, .large])
        }
        #endif
        #if MODULE_ARTICLES && os(iOS)
        .sheet(isPresented: $showsArticles) { ArticlesSheet() }
        #endif
    }

    /// In a sidebar the system fills a row with its own gray while a finger drags it, and that gray is not the
    /// sidebar's: 39, 38, 41 on 23, 26, 30 in Dark Mode on an iPad Pro (2026-12-15). Such a row stays clear. The
    /// selected row keeps the system's fill, which does match.
    private func background(of entry: Entry) -> Color? {
        #if os(iOS)
        widthClass == .regular && selection != entry.id ? .clear : nil
        #else
        nil
        #endif
    }

    /// Each row has a button, so it goes wherever the title goes and nothing is drawn over it.
    @ViewBuilder
    private var taskRows: some View {
        if task.save == .owed { UnsavedRow(task: task) }
        if task.isSlow { WorkingRow(stop: task.cancel) }
    }

    /// The message in place of the list: the first-run empty view, or the system's own view for a search with no
    /// match, which says what was typed.
    @ViewBuilder
    private var message: some View {
        if messageReplacesList {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spacing) {
                    if wrapsTitle {
                        ProductTitle()
                            .padding(.horizontal)
                    }
                    taskRows
                        .padding(.horizontal)
                    messageView
                }
            }
        } else {
            messageView
        }
    }

    @ViewBuilder
    private var messageView: some View {
        if showsEmpty {
            EmptyEntries(task: task)
                #if DEBUG && os(iOS)
            .watchMotion("The empty list message", following: pull)
                #endif
        } else {
            ContentUnavailableView.search(text: query)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                task.start()
            } label: {
                Label("Start", systemImage: "plus")
            }
            .help("Start the task")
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
            .help("Show your badges")
        }
        #endif
        #if MODULE_INTELLIGENCE
        SummaryAction(task: task, intelligence: intelligence)
        #endif
        #if !os(macOS)
        // Settings keeps its own button and never moves into an overflow menu, so a person can
        // see where the settings are and what the button opens. On Mac they are the Settings
        // window in the app menu; see `AppMain.swift`.
        if Product.themeLayout != .tabs {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    #if os(iOS)
                    if usesSideMenu { menuOpen = true } else { showsSettings = true }
                    #else
                    showsSettings = true
                    #endif
                } label: {
                    if usesSideMenu {
                        Label("Menu", systemImage: "line.3.horizontal")
                    } else if Product.themeLayout == .sidebar {
                        Label("Settings", systemImage: "gearshape")
                    } else {
                        Label(Product.settingsEntry.title, systemImage: Product.settingsEntry.symbol)
                    }
                }
            }
        }
        #endif
    }

    private func delete(_ entry: Entry) {
        task.remove(entry, undo: undoManager)
    }

    #if os(macOS)
    private func deleteSelected() {
        if let entry = task.entry(selection) { delete(entry) }
    }
    #endif
}

#if os(macOS)
extension View {
    /// Edit > Find (⌘F) puts the cursor in this view's search field.
    fileprivate func findsResults(focus: FocusState<Bool>.Binding) -> some View {
        searchFocused(focus)
            .focusedSceneValue(\.findResults) { focus.wrappedValue = true }
    }
}
#endif

/// The product's name as a title that wraps, for the sizes where the navigation bar's title would be cut off.
private struct ProductTitle: View {
    var body: some View {
        Text(Product.name)
            .themeFont(.largeTitle, weight: .bold)
            .accessibilityAddTraits(.isHeader)
    }
}

#Preview {
    RootView(task: FirstTask())
        #if MODULE_BADGES
    .environment(BadgeShelf())
        #endif
}
