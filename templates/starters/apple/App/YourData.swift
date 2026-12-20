import SwiftUI

/// Everything Erase Everything clears and Export Your Data reads: the files and keys `Store` declares, and the same data
/// in memory.
struct Holdings {
    let task: FirstTask
    var storage = Storage.standard
    var crashReports = CrashReports.shared
    #if MODULE_FIRST_RUN
    var firstRun: FirstRun?
    #endif
    #if SENSORS
    var sensors: SensorSwitches?
    #endif
    #if MODULE_BADGES
    var badges: BadgeShelf?
    #endif
    #if MODULE_PINS
    var pins: PinShelf?
    #endif
    #if MODULE_APP_INTENTS
    var searchIndex: ResultsIndex?
    #endif
    #if MODULE_ATTACHMENTS
    var attachments: AttachmentShelf?
    #endif
    #if MODULE_COMMERCE_STOREKIT2
    var purchases: Purchases?
    #endif
    #if MODULE_VOICE
    var voice: VoiceSession?
    #endif

    /// What Export Your Data writes: the files, and what is on screen while the disk could not take it.
    var export: ExportFile {
        var file = ExportFile(storage: storage, unsavedResults: task.unsaved)
        #if MODULE_FIRST_RUN
        file.unsavedAnswers = firstRun?.unsaved
        #endif
        return file
    }
}

/// Erases everything the app saved, in one order.
@Observable
final class Eraser {
    private(set) var phase = ErasePhase.idle

    /// What the confirmation says will go, from the stores this app has.
    static var message: String {
        var named: [String] = []
        for store in Store.allCases where store.isInThisApp {
            let phrase = String(localized: store.holds)
            if !named.contains(phrase) { named.append(phrase) }
        }
        #if MODULE_SHORTCUTS && os(macOS)
        let settings = String(localized: "your settings")
        if StartShortcut.recorded != nil && !named.contains(settings) { named.append(settings) }
        #endif
        let message = String(localized: "This removes \(named.formatted(.list(type: .and))) from this device. You cannot undo it.")
        #if MODULE_COMMERCE_STOREKIT2
        return message + "\n\n" + String(localized: "What you bought stays with your Apple Account. The app finds it again the next time it opens.")
        #else
        return message
        #endif
    }

    /// Crash reports go first, so consent to save one ends before anything else does.
    func erase(_ holdings: Holdings) async {
        guard send(.erase) else { return }
        var complete = await holdings.crashReports.erase()
        // No `default`, so a new store does not compile until erase says what it does with it.
        for store in Store.allCases {
            switch store {
            case .results:
                complete = await holdings.task.erase() && complete
            case .sync:
                break  // Its folder, which the erase below removes. The open store forgot itself with the results.
            case .answers:
                #if MODULE_FIRST_RUN
                if let firstRun = holdings.firstRun {
                    // It deletes the file first and keeps the answers on screen when it cannot. `Storage.erase` must not
                    // delete under them, or the next answer would write them back.
                    complete = firstRun.erase() && complete
                    continue
                }
                #endif
                break
            case .badges:
                #if MODULE_BADGES
                holdings.badges?.erase(through: holdings.task.finished)
                #endif
                break
            case .sensors:
                #if SENSORS
                holdings.sensors?.erase()
                #endif
                break
            case .reminder:
                #if MODULE_NOTIFICATIONS
                Reminder.erase()
                #endif
                break
            case .notifications:
                #if MODULE_NOTIFICATIONS
                // Every schedule, every notification on screen, and the number on the icon. Its keys go below.
                await Notifier.shared.erase()
                #endif
                break
            case .alarms:
                #if MODULE_ALARMS && os(iOS)
                // Every timer and alarm the app set. The system holds them, so they go before the keys do.
                await AlarmShelf.shared.erase()
                #endif
                break
            case .mascot:
                break  // Only its key.
            case .liveActivity:
                break  // Only its key.
            case .haptics:
                break  // Only its key.
            case .review:
                break  // Only its keys.
            case .window:
                break  // Only its key.
            case .crashReports:
                continue  // Erased above, under its own rules.
            case .pins:
                #if MODULE_PINS
                holdings.pins?.erase()
                #endif
            case .purchases:
                #if MODULE_COMMERCE_STOREKIT2
                // What the person bought is not here to erase. The model keeps what it holds for this launch, writes
                // nothing more, and the next launch asks the App Store and writes the record again.
                holdings.purchases?.stopWriting()
                #endif
                break
            case .glance:
                #if MODULE_WIDGETS
                // The file is in the app group's folder, which `Storage.erase` below does not reach.
                complete = GlanceFeed.shared.erase() && complete
                #endif
                break
            case .searchIndex:
                #if MODULE_APP_INTENTS
                if let index = holdings.searchIndex {
                    // Its record of a removal the system has not confirmed must outlive a failed erase, so the
                    // app asks again. `Storage.erase` would delete that record.
                    complete = await index.erase() && complete
                    continue
                }
                #endif
                break
            case .articles:
                #if MODULE_ARTICLES
                if holdings.storage.support == Storage.standard.support { ArticleLibrary.shared.forget() }
                #endif
            case .attachments:
                #if MODULE_ATTACHMENTS
                // First what is in memory, so nothing still being added is kept. Then its folder, below.
                holdings.attachments?.forget()
                #endif
                #if MODULE_VOICE
                // A recording that is still going stops, so it does not write into a folder that is gone.
                holdings.voice?.erase()
                #endif
                break
            }
            complete = holdings.storage.erase(store) && complete
        }
        #if MODULE_ACTIVE_ACTIVITY && os(iOS)
        await TaskActivity.removeAll()
        #endif
        #if MODULE_SHORTCUTS && os(macOS)
        if holdings.storage.support == Storage.standard.support { StartShortcut.clear() }
        #endif
        send(complete ? .erased : .failed)
    }

    @discardableResult
    private func send(_ event: EraseEvent) -> Bool {
        guard let next = phase.next(event) else { return false }
        phase = next
        return true
    }
}

/// Export Your Data and Erase Everything, at the end of Settings.
struct YourDataSection: View {
    @Environment(FirstTask.self) private var task: FirstTask?
    #if MODULE_FIRST_RUN
    @Environment(FirstRun.self) private var firstRun: FirstRun?
    #endif
    #if SENSORS
    @Environment(SensorSwitches.self) private var sensors: SensorSwitches?
    #endif
    #if MODULE_BADGES
    @Environment(BadgeShelf.self) private var badges: BadgeShelf?
    #endif
    #if MODULE_PINS
    @Environment(PinShelf.self) private var pins: PinShelf?
    #endif
    #if MODULE_APP_INTENTS
    @Environment(ResultsIndex.self) private var searchIndex: ResultsIndex?
    #endif
    #if MODULE_ATTACHMENTS
    @Environment(AttachmentShelf.self) private var attachments: AttachmentShelf?
    #endif
    #if MODULE_COMMERCE_STOREKIT2
    @Environment(Purchases.self) private var purchases: Purchases?
    #endif
    #if MODULE_VOICE
    @Environment(VoiceSession.self) private var voice: VoiceSession?
    #endif
    @State private var eraser = Eraser()
    @State private var asks = false

    var body: some View {
        if let task {
            Section("Your Data") {
                ShareLink(
                    item: DataExport(name: "\(Product.name) Data") { try holdings(task).export.data() },
                    preview: SharePreview("\(Product.name) Data")
                ) {
                    Label("Export Your Data", systemImage: "square.and.arrow.up")
                }
                Button("Erase Everything", role: .destructive) {
                    asks = true
                }
                .foregroundStyle(.destructiveText)
                .disabled(eraser.phase == .erasing)
                .confirmationDialog("Erase Everything?", isPresented: $asks, titleVisibility: .visible) {
                    Button("Erase Everything", role: .destructive) {
                        let holdings = holdings(task)
                        Task { await eraser.erase(holdings) }
                    }
                } message: {
                    Text(Eraser.message)
                }
                switch eraser.phase {
                case .idle, .erasing:
                    EmptyView()
                case .failed:
                    Text("Choose Erase Everything again. Some of your data could not be erased.")
                }
            }
        }
    }

    private func holdings(_ task: FirstTask) -> Holdings {
        var holdings = Holdings(task: task)
        #if MODULE_FIRST_RUN
        holdings.firstRun = firstRun
        #endif
        #if SENSORS
        holdings.sensors = sensors
        #endif
        #if MODULE_BADGES
        holdings.badges = badges
        #endif
        #if MODULE_PINS
        holdings.pins = pins
        #endif
        #if MODULE_APP_INTENTS
        holdings.searchIndex = searchIndex
        #endif
        #if MODULE_ATTACHMENTS
        holdings.attachments = attachments
        #endif
        #if MODULE_COMMERCE_STOREKIT2
        holdings.purchases = purchases
        #endif
        #if MODULE_VOICE
        holdings.voice = voice
        #endif
        return holdings
    }
}
