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
    @State private var showsSettings = false
    #if MODULE_BADGES
    @State private var showsBadges = false
    #endif
    @Environment(\.undoManager) private var undoManager
    @Environment(\.dynamicTypeSize) private var textSize

    /// A large navigation title stays on one line, so a long name is cut at the largest text sizes.
    /// Apple's Settings moves its titles into the list at those sizes, where they wrap, and so does this.
    private var wrapsTitle: Bool { textSize.isAccessibilitySize }

    private var showsEmpty: Bool { task.entries.isEmpty && !task.isSlow }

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
                if task.isSlow { WorkingRow(stop: task.cancel) }
                if wrapsTitle && showsEmpty {
                    // Over the list, a tall empty state would cover the title that is the list's first row.
                    EmptyEntries(task: task)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .selectionDisabled()
                }
                ForEach(task.entries) { entry in
                    EntryRow(entry: entry)
                }
                .onDelete { offsets in
                    offsets.map { task.entries[$0] }.forEach(delete)
                }
            }
            .overlay {
                if showsEmpty && !wrapsTitle { EmptyEntries(task: task) }
            }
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
