#if MODULE_HAPTICS
import SwiftUI

#if DEBUG

/// Compare the two sets and adjust a pattern before putting it in the app.
struct HapticsGallery: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.hapticStrength) private var strength
    @State private var style: HapticStyle = .ours

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker(selection: $style) {
                        ForEach(HapticStyle.allCases, id: \.self) { Text(verbatim: $0.rawValue).tag($0) }
                    } label: {
                        Text(verbatim: "Playback")
                    }
                    .pickerStyle(.segmented)
                    NavigationLink {
                        HapticMixer()
                    } label: {
                        Text(verbatim: "Mixer")
                    }
                } footer: {
                    Text(verbatim: HapticGalleryNote.device(style: style))
                }
                ForEach(HapticGalleryNote.groups, id: \.title) { group in
                    Section {
                        ForEach(group.haptics) { HapticRow(haptic: $0) }
                    } header: {
                        Text(verbatim: group.title)
                    }
                }
                Section {
                    DialRow()
                    SliderRow()
                    SnapRow()
                } header: {
                    Text(verbatim: "Controls that tick")
                }
                Section {
                    ForEach(HapticPattern.allCases) { pattern in
                        if pattern.isLive { LivePatternRow(pattern: pattern) } else { PatternRow(pattern: pattern) }
                    }
                } header: {
                    Text(verbatim: "Core Haptics patterns")
                } footer: {
                    Text(verbatim: HapticGalleryNote.engine)
                }
            }
            .environment(\.hapticStyle, style)
            .onChange(of: scenePhase == .active && strength > 0, initial: true) { _, shouldPrepare in
                if shouldPrepare { HapticEngine.shared.prepare() }
            }
            .navigationTitle(Text(verbatim: "Haptics Gallery"))
            #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                // The close button follows the one in `AboutView.swift`.
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }
}

/// The row uses the same route as a view that marks this moment.
private struct HapticRow: View {
    let haptic: Haptic
    @Environment(\.hapticStyle) private var style
    @State private var plays = 0

    var body: some View {
        Button {
            plays += 1
        } label: {
            VStack(alignment: .leading, spacing: Theme.gap(4)) {
                Text(verbatim: haptic.title)
                    .themeFont(.headline)
                Text(verbatim: haptic.use)
                    .themeFont(.subheadline)
                    .foregroundStyle(Color.secondary)
                Text(verbatim: HapticGalleryNote.platforms(of: haptic, style: style))
                    .themeFont(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
        .themePlainButton()
        .haptic(haptic, trigger: plays)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: "Plays this haptic"))
    }
}

/// A tap plays the pattern once.
private struct PatternRow: View {
    let pattern: HapticPattern
    @Environment(\.hapticStrength) private var strength

    var body: some View {
        Button {
            HapticEngine.shared.play(pattern, strength: strength)
        } label: {
            VStack(alignment: .leading, spacing: Theme.gap(4)) {
                Text(verbatim: pattern.rawValue)
                    .themeFont(.headline)
                Text(verbatim: pattern.use)
                    .themeFont(.subheadline)
                    .foregroundStyle(Color.secondary)
                if pattern.hasSound {
                    Text(verbatim: "Has a sound.")
                        .themeFont(.caption)
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .themePlainButton()
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: "Plays this pattern"))
    }
}

/// A pattern that follows a drag. Ramp follows position and Texture follows speed.
private struct LivePatternRow: View {
    let pattern: HapticPattern
    @Environment(\.hapticStrength) private var strength
    @State private var isDragging = false
    @State private var last: (x: CGFloat, time: Date)?
    @State private var rest: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap(8)) {
            Text(verbatim: pattern.rawValue)
                .themeFont(.headline)
            Text(verbatim: pattern.use)
                .themeFont(.subheadline)
                .foregroundStyle(Color.secondary)
            GeometryReader { proxy in
                Capsule()  // allow theme-shape: The capsule is the waveform sample.
                    .fill(isDragging ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(height: 44)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { drag in move(to: drag.location.x, width: proxy.size.width) }
                            .onEnded { _ in finish() }
                    )
            }
            .frame(height: 44)
            .accessibilityLabel(Text(verbatim: "Drag to play \(pattern.rawValue)"))
        }
        .onDisappear { finish() }
    }

    private func finish() {
        rest?.cancel()
        if isDragging { HapticEngine.shared.endLive() }
        isDragging = false
        last = nil
    }

    private func move(to x: CGFloat, width: CGFloat) {
        let engine = HapticEngine.shared
        if !isDragging {
            isDragging = true
            engine.beginLive(pattern, strength: strength)
        }
        let now = Date()
        // A drag across the strip in half a second reaches full speed.
        let speed = last.map { abs(x - $0.x) / max(now.timeIntervalSince($0.time), 0.001) / max(width, 1) * 0.5 } ?? 0
        last = (x, now)
        if pattern == .ramp {
            let position = x / max(width, 1)
            engine.updateLive(intensity: position, sharpness: position - 0.5)
        } else {
            engine.updateLive(intensity: speed)
            rest?.cancel()
            rest = Task {
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { finish() }
            }
        }
    }
}

/// A dial with ten detents.
private struct DialRow: View {
    @State private var value = 0.5

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: Theme.gap(4)) {
                Text(verbatim: "Dial")
                    .themeFont(.headline)
                Text(verbatim: "Ticks at each of twenty detents and stops softly at either end.")
                    .themeFont(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
            Spacer()
            HapticDial(value: $value, ticks: 20) { Text(verbatim: "Dial") }
        }
    }
}

/// A slider with four detents, a texture under the thumb, and a soft stop at each end.
private struct SliderRow: View {
    @State private var value = 0.5

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap(4)) {
            Text(verbatim: "Slider")
                .themeFont(.headline)
            Text(verbatim: "Ticks at four detents, a texture that follows the speed, and a soft stop at each end.")
                .themeFont(.subheadline)
                .foregroundStyle(Color.secondary)
            Slider(value: $value, in: 0...1) { Text(verbatim: "Slider") }
                .hapticSlider(value: value, in: 0...1, ticks: 4)
        }
    }
}

/// Apple's own example of canvas feedback: a square dragged over gridlines plays `.snapped` as it lines up with one. An
/// Apple Pencil Pro on a compatible iPad answers it (Apple, "Playing haptic feedback in your app", read 2026-12-15).
private struct SnapRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset = CGSize.zero
    @State private var origin = CGSize.zero
    @State private var isAligned = false
    @State private var landings = 0
    @State private var room = CGSize.zero
    private let grid = 40.0

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap(8)) {
            Text(verbatim: "Snap")
                .themeFont(.headline)
            Text(verbatim: "Drag the square across the lines. It plays Snapped as it lines up with one, and it goes to the nearest corner when you let go.")
                .themeFont(.subheadline)
                .foregroundStyle(Color.secondary)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    var lines = Path()
                    for x in stride(from: 0.0, through: size.width, by: grid) {
                        lines.move(to: CGPoint(x: x, y: 0))
                        lines.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in stride(from: 0.0, through: size.height, by: grid) {
                        lines.move(to: CGPoint(x: 0, y: y))
                        lines.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(lines, with: .color(.secondary.opacity(0.4)), lineWidth: 1)
                }
                Rectangle()
                    .fill(isAligned ? Color.accentColor : Color.secondary)
                    .frame(width: 24, height: 24)
                    .offset(x: offset.width, y: offset.height)
                    .gesture(
                        DragGesture()
                            .onChanged { drag in
                                offset = CGSize(width: origin.width + drag.translation.width, height: origin.height + drag.translation.height)
                                isAligned = lines(up: offset.width) || lines(up: offset.height)
                            }
                            .onEnded { _ in land() }
                    )
                    .haptic(.snapped, trigger: isAligned) { old, new in !old && new }
                    .haptic(.snapped, trigger: landings)
            }
            .frame(height: 160)
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: {
                room = $0
            }
            .clipShape(Rectangle())
            .accessibilityLabel(Text(verbatim: "A square to drag across gridlines"))
        }
    }

    /// Moves the square to the nearest place where two lines cross, inside the grid.
    private func land() {
        func nearest(_ position: Double, _ length: Double) -> Double {
            let last = max((length / grid).rounded(.down) * grid - grid, 0)
            return min(max((position / grid).rounded() * grid, 0), last)
        }
        withAnimation(Theme.animation(reduceMotion: reduceMotion)) {
            offset = CGSize(width: nearest(offset.width, room.width), height: nearest(offset.height, room.height))
        }
        origin = offset
        // Lining up plays by itself. A square that was already in line on one side needs a tap of its own.
        if isAligned { landings += 1 }
        isAligned = true
    }

    /// Whether a position is within 3 points of a gridline.
    private func lines(up position: Double) -> Bool {
        let remainder = position.truncatingRemainder(dividingBy: grid)
        return min(abs(remainder), abs(grid - abs(remainder))) < 3
    }
}

/// The gallery groups and playback notes.
@MainActor
enum HapticGalleryNote {
    static let groups: [(title: String, haptics: [Haptic])] = [
        ("The outcome of a task", [.succeeded, .warned, .failed]),
        ("A value moving through steps", [.picked, .switchedOn, .switchedOff, .reachedMinimum, .reachedMaximum]),
        ("A value crossing a threshold", [.rose, .fell]),
        ("An activity", [.started, .stopped]),
        ("A drag or a drawing", [.snapped, .levelChanged, .pathCompleted]),
        ("Two things meeting", [.bumped, .bumpedLight, .bumpedMedium, .bumpedHeavy, .bumpedRigid, .bumpedSolid, .bumpedSoft]),
        ("A control pressed and let go", [.pressedButton, .pressedIconButton, .pressedSlider, .pressedToggle, .pressedTab, .releasedSlider]),
        ("A reminder or signal", [.nudged, .buzzed]),
    ]

    static func playsOurs(_ style: HapticStyle) -> Bool {
        style == .ours && HapticEngine.shared.isSupported
    }

    static func device(style: HapticStyle) -> String {
        if playsOurs(style) {
            return "This iPhone uses Ours. A moment uses Apple feedback if the engine cannot play it."
        }
        return switch HapticDevice.current {
        case .phone: "These moments use Apple feedback."
        case .pad: "These moments use Apple feedback. An iPad may play feedback through a supported accessory."
        case .mac: "These moments use Apple feedback. A Force Touch trackpad can play it while a finger is on it."
        }
    }

    static var engine: String {
        HapticEngine.shared.isSupported
            ? "These six patterns use Core Haptics on iPhone in either mode."
            : "These six patterns require Core Haptics on iPhone."
    }

    static func platforms(of haptic: Haptic, style: HapticStyle) -> String {
        let order: [(Haptic.Platform, String)] = [(.iOS, "iOS"), (.macOS, "macOS"), (.watchOS, "watchOS"), (.visionOS, "visionOS")]
        let names = order.filter { haptic.plays.contains($0.0) }.map(\.1).formatted(.list(type: .and))
        if playsOurs(style) { return "Ours plays on iPhone. Apple plays on \(names)." }
        return haptic.playsHere ? "Apple plays on \(names)." : "Apple plays on \(names) only."
    }
}
#endif
#endif
