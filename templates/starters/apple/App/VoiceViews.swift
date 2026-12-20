#if MODULE_VOICE
import SwiftUI

// What a person sees of a voice note: the recorder, the bar that says it is recording, and the player. Each reads the phase of
// `VoiceSession`, and every phase has a screen. The rules are in `VoiceSession.swift`.

extension AttachmentKind {
    /// The voice note. Its id is saved with each recording, so it never changes.
    static let voice = AttachmentKind(
        id: "voice", title: "Voice Note", symbol: "mic",
        isAvailable: { voiceNotesCanBeMade },
        make: { entry in AnyView(VoiceRecorderScreen(entry: entry)) },
        open: { attachment in AnyView(VoiceOpenScreen(attachment: attachment)) })

    /// A voice note needs the microphone sensor to be named in `product.json`, which gives the permission its reason, and a
    /// microphone on this device.
    private static var voiceNotesCanBeMade: Bool {
        #if SENSORS
        Sensor.all.first { $0.id == "microphone" }?.isOnThisDevice() ?? false
        #else
        false
        #endif
    }
}

extension VoiceSession {
    /// The session an app runs with: the device's microphone and speech, and the attachment shelf for the recordings.
    static func system(shelf: AttachmentShelf) -> VoiceSession {
        VoiceSession(
            recorder: EngineRecorder(), speech: DeviceSpeech(), microphone: SystemMicrophone(), store: ShelfVoiceStore(shelf: shelf),
            keepsGoingInBackground: appRecordsInTheBackground())
    }
}

/// Keeps recordings and their words on the attachment shelf, so Undo, Erase Everything, and the export treat them as they treat
/// any attachment.
final class ShelfVoiceStore: VoiceStore {
    private let shelf: AttachmentShelf
    /// What `begin` made, since a result that Undo brought back has a new id and the shelf looks an attachment up by its old one.
    private var made: [UUID: EntryAttachment] = [:]

    init(shelf: AttachmentShelf) {
        self.shelf = shelf
    }

    func begin(on entry: UUID) async throws -> VoiceTake {
        // Nothing is in the file until the recorder opens it, and the attachment is a whole one from the first moment.
        let name = String(localized: "Voice Note") + ".caf"
        let attachment = try await shelf.add(.data(Data()), kind: AttachmentKind.voice.id, name: name, to: entry)
        made[attachment.id] = attachment
        return VoiceTake(id: attachment.id, entry: entry, file: attachment.content)
    }

    func keepWords(_ transcript: VoiceTranscript, for take: VoiceTake) throws {
        guard let attachment = made[take.id] ?? shelf.attachments(of: take.entry).first(where: { $0.id == take.id }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let files = try transcript.files()
        try shelf.write(files.text, named: VoiceTranscript.textName, beside: attachment)
        if let times = files.times {
            try shelf.write(times, named: VoiceTranscript.timesName, beside: attachment)
        }
    }

    func discard(_ take: VoiceTake) {
        guard let attachment = made[take.id] else { return }
        shelf.remove(attachment)
        made[take.id] = nil
    }
}

// MARK: The recorder

/// The screen that makes a voice note. Pulling it down leaves the recording going, and the app shows a bar until it is done.
struct VoiceRecorderScreen: View {
    let entry: Entry.ID
    @Environment(VoiceSession.self) private var session: VoiceSession?

    var body: some View {
        if let session {
            RecorderContent(session: session, entry: entry)
        } else {
            ContentUnavailableView("Voice Notes Are Not Ready", systemImage: "mic.slash", description: Text("Try again after the app opens."))
        }
    }
}

private struct RecorderContent: View {
    let session: VoiceSession
    let entry: Entry.ID
    #if SENSORS
    @Environment(SensorSwitches.self) private var switches: SensorSwitches?
    #endif
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.gap(16)) {
                status
                Text(VoiceTime.shown(session.seconds))
                    .themeFont(.largeTitle).monospacedDigit()
                    .accessibilityLabel(VoiceTime.spoken(session.seconds))
                    .accessibilityAddTraits(.updatesFrequently)
                LevelMeter(level: session.level, isLive: session.phase == .recording)
                WordsSection(session: session)
                controls
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Voice Note")
            #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { Task { await session.done() } }  // allow action-unseen: The recorder shows Finishing, then closes.
                        .disabled(session.phase != .recording && session.phase != .paused)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { session.screenAppeared() }
        .onDisappear { session.screenDisappeared() }
        .task { session.appCameBack() }
        .onChange(of: session.phase) { _, phase in
            if phase == .done {
                dismiss()
                session.screenClosedAfterDone()
            }
        }
        // The microphone opens a moment after the press, often with the phone at the person's mouth, so they feel it open
        // and close instead of watching for the red button.
        .modifier(RecordingFeel(phase: session.phase))
    }

    /// What the person is told, for each phase.
    @ViewBuilder
    private var status: some View {
        switch session.phase {
        case .ready:
            Text(
                "Record with the microphone. If this device can write down what you say, the words appear here. They are made on this device, and nothing is sent anywhere."
            )
            .themeFont(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        case .starting:
            ProgressView("Getting ready")
        case .recording:
            Label("Recording", systemImage: "record.circle.fill")
                .foregroundStyle(.red)
                .themeFont(.headline)
        case .paused:
            VStack(spacing: Theme.gap(4)) {
                Label("Paused", systemImage: "pause.circle")
                    .themeFont(.headline)
                if let notice = session.notice {
                    Text(notice.sentence)
                        .themeFont(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
        case .finishing, .done:
            ProgressView("Keeping your voice note")
        case .denied:
            ContentUnavailableView {
                Label("The Microphone Is Off", systemImage: "mic.slash")
            } description: {
                Text("Allow the microphone for this app in Settings to record a voice note. Everything else in the app works without it.")
            } actions: {
                OpenSettingsButton()
            }
        case .unavailable:
            ContentUnavailableView(
                "No Microphone", systemImage: "mic.slash",
                description: Text("This device has no microphone to record with. Everything else in the app works without it."))
        case .failed:
            ContentUnavailableView {
                Label(session.failure?.title ?? "The Recording Stopped", systemImage: "exclamationmark.triangle")
            } description: {
                Text(session.failure?.sentence ?? "What you recorded is kept.")
            }
        }
    }

    private var controls: some View {
        VStack(spacing: Theme.gap(8)) {
            Button(action: primary) {
                Image(systemName: primarySymbol)
                    .themeFont(.title)
                    .frame(width: 44, height: 44)
            }
            .themePrimaryButton()
            .buttonBorderShape(.circle)
            .controlSize(.extraLarge)
            .tint(session.phase == .recording ? .red : .accentColor)
            .disabled(!canPress)
            .accessibilityLabel(primaryLabel)
            Text(primaryLabel)
                .themeFont(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var canPress: Bool {
        switch session.phase {
        case .ready, .recording, .paused, .failed: true
        case .starting, .finishing, .done, .denied, .unavailable: false
        }
    }

    private var primarySymbol: String {
        switch session.phase {
        case .recording: "pause.fill"
        case .paused: "mic.fill"
        case .ready, .failed, .starting, .finishing, .done, .denied, .unavailable: "mic.fill"
        }
    }

    private var primaryLabel: LocalizedStringKey {
        switch session.phase {
        case .recording: "Pause"
        case .paused: "Go On"
        case .failed: "Record Again"
        case .ready, .starting, .finishing, .done, .denied, .unavailable: "Record"
        }
    }

    private func primary() {
        switch session.phase {
        case .recording:
            session.pause()
        case .paused:
            session.resume()
        case .ready, .failed:
            // Choosing Record is the person turning the microphone on. Settings shows the same switch.
            #if SENSORS
            if let sensor = Sensor.all.first(where: { $0.id == "microphone" }) { switches?.turn(sensor, on: true) }
            #endif
            Task { await session.record(on: entry) }
        case .starting, .finishing, .done, .denied, .unavailable:
            break
        }
    }
}

/// A bar that moves with the voice. With Reduce Motion it still moves, since it is the reading itself and not decoration.
private struct LevelMeter: View {
    let level: Double
    let isLive: Bool

    var body: some View {
        GeometryReader { box in
            Capsule()  // allow theme-shape: The capsule marks a changing audio level.
                .fill(.quaternary)
                .overlay(alignment: .leading) {
                    Capsule()  // allow theme-shape: The capsule marks a changing audio level.
                        .fill(isLive ? Color.red : Color.secondary)
                        .frame(width: max(8, box.size.width * level))
                }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

private struct WordsSection: View {
    let session: VoiceSession

    var body: some View {
        VStack(spacing: Theme.gap(8)) {
            switch session.words {
            case .downloading(let done):
                VStack(spacing: Theme.gap(4)) {
                    ProgressView(value: done)
                    Text("Getting the language for words. Your recording works, and the words come after you finish.")
                        .themeFont(.footnote)
                        .foregroundStyle(.secondary)
                }
            case .later:
                Text("The words come after you finish.")
                    .themeFont(.footnote)
                    .foregroundStyle(.secondary)
            case .unknown, .unsupported, .live:
                EmptyView()
            }
            if session.words == .live {
                ScrollView {
                    Text(heard)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .accessibilityLabel("Words")
                        .accessibilityAddTraits(.updatesFrequently)
                }
                .defaultScrollAnchor(.bottom)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

extension WordsSection {
    /// What has been said, with the phrase still being made in the secondary color.
    fileprivate var heard: AttributedString {
        var pending = AttributedString(session.pendingWords)
        pending.foregroundColor = .secondary
        return AttributedString(session.transcript.text) + pending
    }
}

private struct OpenSettingsButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Open Settings") {
            #if os(macOS)
            let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
            #else
            let address = UIApplication.openSettingsURLString
            #endif
            if let url = URL(string: address) { openURL(url) }
        }
        .themePrimaryButton()
    }
}

// MARK: The bar

extension View {
    /// Says in the app's own window that a voice note is recording, also when its screen is pulled down, with Pause and Done. It
    /// also pauses the recording when the app leaves the screen without the audio background mode, and resets the session after
    /// Done. Put it on the app's root, inside the environment.
    func voiceBar(_ session: VoiceSession) -> some View {
        modifier(VoiceBar(session: session))
    }
}

private struct VoiceBar: ViewModifier {
    let session: VoiceSession
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var shows = false
    @Namespace private var glass

    /// The bar stands in while the recorder's own screen is not up.
    private var showsBar: Bool { session.isActive && session.screens == 0 }
    private var motion: Animation? { Theme.animation(reduceMotion: reduceMotion) }

    func body(content: Content) -> some View {
        content
            // A safe area bar, so what scrolls under the controls fades at the edge as it does under a system bar.
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if showsBar {
                    bar.transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(motion, value: showsBar)
            .sheet(isPresented: $shows) {
                if let entry = session.entry {
                    VoiceRecorderScreen(entry: entry)
                        #if os(macOS)
                    .frame(minWidth: 480, minHeight: 400)
                        #endif
                }
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background: session.appLeftTheScreen()
                case .active: session.appCameBack()
                case .inactive: break
                @unknown default: break
                }
            }
            .onChange(of: session.phase) { _, phase in
                if phase == .done, session.screens == 0 { session.screenClosedAfterDone() }
            }
    }

    /// Each control is glass and nothing under them is, so one layer of glass lies over the content. Pause and Go On
    /// share an id, so the one glass shape changes into the other.
    private var bar: some View {
        GlassEffectContainer(spacing: Theme.gap(8)) {
            HStack(spacing: Theme.gap(8)) {
                Button {
                    shows = true
                } label: {
                    Label {
                        Text(VoiceTime.shown(session.seconds)).monospacedDigit()
                    } icon: {
                        Image(systemName: session.phase == .recording ? "record.circle.fill" : "pause.circle")
                            .foregroundStyle(session.phase == .recording ? Color.red : Color.secondary)
                    }
                }
                .labelStyle(.titleAndIcon)
                .accessibilityLabel(session.phase == .recording ? Text("Recording") : Text("Paused"))
                .accessibilityValue(VoiceTime.spoken(session.seconds))
                .accessibilityHint("Opens the voice note")
                Spacer()
                if session.phase == .recording {
                    Button("Pause", systemImage: "pause.fill") { session.pause() }
                        .glassEffectID("pauseOrGoOn", in: glass)
                } else if session.phase == .paused {
                    Button("Go On", systemImage: "mic.fill") { session.resume() }
                        .glassEffectID("pauseOrGoOn", in: glass)
                }
                doneButton
                    // Glass, and a solid fill in the text color with Increase Contrast.
                    .themePrimaryButton(glass: true, highContrastTint: true)
            }
        }
        .animation(motion, value: session.phase)
        .labelStyle(.titleOnly)
        .themeGlassButton()
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, Theme.gap(8))
    }

    private var doneButton: some View {
        Button {  // allow action-unseen: The recorder shows Finishing, then closes.
            Task { await session.done() }
        } label: {
            if contrast == .increased {
                Text("Done").foregroundStyle(.background)
            } else {
                Text("Done").readableOnAccent()
            }
        }
        .disabled(session.phase != .recording && session.phase != .paused)
    }
}

// MARK: The player

/// Opens a voice note. One that is still being recorded opens the recorder, and the rest open the player.
struct VoiceOpenScreen: View {
    let attachment: EntryAttachment
    @Environment(VoiceSession.self) private var session: VoiceSession?

    var body: some View {
        if session?.recordingID == attachment.id {
            VoiceRecorderScreen(entry: attachment.entry)
        } else {
            VoicePlayerScreen(attachment: attachment)
        }
    }
}

struct VoicePlayerScreen: View {
    let attachment: EntryAttachment
    @Environment(VoiceSession.self) private var session: VoiceSession?
    @Environment(\.dismiss) private var dismiss
    @State private var playback: VoicePlayback?
    @State private var transcript: VoiceTranscript?
    @State private var couldNotOpen = false

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.gap(16)) {
                if let playback {
                    controls(playback)
                    words(playback)
                } else if couldNotOpen {
                    ContentUnavailableView(
                        "This Voice Note Could Not Be Opened", systemImage: "waveform.slash",
                        description: Text("The recording is still on the result. Share it to open it in another app."))
                } else {
                    ThemeLoading()
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Voice Note")
            #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: attachment.content)
                }
            }
        }
        .task {
            if let player = DevicePlayer(file: attachment.content) {
                playback = VoicePlayback(player: player, transcript: nil)
            } else {
                couldNotOpen = true
            }
        }
        .task(id: session?.writing) { await readWords() }
        .onDisappear { playback?.stop() }
    }

    /// Reads the words saved beside the recording, and asks for them to be written when there are none and the device can.
    private func readWords() async {
        let found = VoiceTranscript.read(in: attachment.folder)
        transcript = found
        if found == nil, let session {
            session.writeWords(of: VoiceTake(id: attachment.id, entry: attachment.entry, file: attachment.content))
        }
        playback?.transcript = found
    }

    @ViewBuilder
    private func controls(_ playback: VoicePlayback) -> some View {
        VStack(spacing: Theme.gap(12)) {
            Slider(
                value: Binding(get: { playback.time }, set: { playback.seek(to: $0) }), in: 0...max(playback.duration, 0.1)
            ) {
                Text("Position")
            }
            .accessibilityValue(VoiceTime.spoken(playback.time))
            HStack {
                Text(VoiceTime.shown(playback.time)).monospacedDigit()
                Spacer()
                Text(VoiceTime.shown(playback.duration)).monospacedDigit()
            }
            .themeFont(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
            HStack(spacing: Theme.gap(32)) {
                Button("Back 15 Seconds", systemImage: "gobackward.15") { playback.skipBack() }
                    .labelStyle(.iconOnly)
                    .themeFont(.title2)
                Button(playback.isPlaying ? "Pause" : "Play", systemImage: playback.isPlaying ? "pause.fill" : "play.fill") {
                    playback.toggle()
                }
                .labelStyle(.iconOnly)
                .themeFont(.title)
                .themePrimaryButton()
                .buttonBorderShape(.circle)
                .controlSize(.extraLarge)
                .disabled(session?.isActive == true)
                Menu {
                    Picker("Speed", selection: Binding(get: { playback.speed }, set: { playback.setSpeed($0) })) {
                        ForEach(VoicePlayback.speeds, id: \.self) { Text(VoiceTime.speed($0)).tag($0) }
                    }
                } label: {
                    Text(VoiceTime.speed(playback.speed))
                        .monospacedDigit()
                }
                .accessibilityLabel("Speed")
            }
            .themePlainButton()
            if playback.couldNotPlay {
                Text("Could not play this voice note. Select Play to try again.")
                    .themeFont(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: playback.isPlaying) {
            while playback.isPlaying {
                try? await Task.sleep(for: .milliseconds(200))
                playback.refresh()
            }
        }
    }

    @ViewBuilder
    private func words(_ playback: VoicePlayback) -> some View {
        if let transcript, !transcript.isEmpty {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.gap(8)) {
                        ForEach(Array(transcript.phrases.enumerated()), id: \.offset) { index, phrase in
                            Text(phrase.text)
                                .fontWeight(playback.phrase == index ? .semibold : .regular)
                                .foregroundStyle(playback.phrase == index || playback.phrase == nil ? .primary : .secondary)
                                .id(index)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                .onChange(of: playback.phrase) { _, index in
                    if let index { proxy.scrollTo(index, anchor: .center) }
                }
            }
            Button("Copy Words", systemImage: "doc.on.doc") { copy(transcript.text) }
        } else if transcript != nil {
            Text("No words were found in this recording.")
                .foregroundStyle(.secondary)
        } else if session?.writing.contains(attachment.id) == true {
            ProgressView("Writing down the words")
        } else {
            Spacer(minLength: 0)
        }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

// MARK: Words for numbers and reasons

/// The time as a person writes it, and as VoiceOver says it.
enum VoiceTime {
    static func shown(_ seconds: TimeInterval) -> String {
        Duration.seconds(Int(seconds)).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    static func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(Int(seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    static func speed(_ rate: Float) -> String {
        rate.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }
}

extension VoiceNotice {
    /// Why it paused, as the screen says it.
    var sentence: LocalizedStringResource {
        switch self {
        case .interrupted: "A call, Siri, or another app's sound took the microphone. Go On when you are ready."
        case .inputLost: "The headphones or microphone you were using went away. Go On when you are ready."
        case .leftTheApp: "It paused when you left the app. Go On when you are back."
        case .stopped: "The system stopped the microphone. Go On when you are ready."
        case .stillBusy: "The microphone is still in use. Try Go On again in a moment."
        }
    }
}

extension VoiceFailure {
    var title: LocalizedStringResource {
        switch self {
        case .outOfSpace: "This Device Is Full"
        case .busy: "The Microphone Is Busy"
        case .noInput, .other: "The Recording Stopped"
        }
    }

    var sentence: LocalizedStringResource {
        switch self {
        case .outOfSpace: "What you recorded is kept. Make some room, then record again."
        case .busy: "A call or another app has the microphone. Try again when it is done."
        case .noInput, .other: "What you recorded is kept. Try again."
        }
    }
}

/// A tap when recording starts or goes on, a softer one when it pauses or finishes, and the failure haptic when it stops on
/// its own.
private struct RecordingFeel: ViewModifier {
    let phase: VoicePhase

    func body(content: Content) -> some View {
        #if MODULE_HAPTICS
        content
            .haptic(.started, trigger: phase, condition: Self.opened)
            .haptic(.stopped, trigger: phase, condition: Self.closed)
            .haptic(.failed, trigger: phase, condition: Self.broke)
        #else
        content
            .sensoryFeedback(.impact(weight: .medium), trigger: phase, condition: Self.opened)
            .sensoryFeedback(.impact(weight: .light), trigger: phase, condition: Self.closed)
            .sensoryFeedback(.error, trigger: phase, condition: Self.broke)
        #endif
    }

    private static func opened(_ old: VoicePhase, _ new: VoicePhase) -> Bool { new == .recording }
    private static func closed(_ old: VoicePhase, _ new: VoicePhase) -> Bool {
        old == .recording && (new == .paused || new == .finishing)
    }
    private static func broke(_ old: VoicePhase, _ new: VoicePhase) -> Bool { new == .failed }
}
#endif
