#if MODULE_HAPTICS
import SwiftUI

#if DEBUG

/// Every haptic of the module on one screen, each played by a tap, with its name and when to use it. It is a tool for the
/// builder, so a Release build leaves it out, and its words are not translated.
///
/// Play each one on an iPhone, because no simulator plays a haptic. A row that says it plays nothing here is one that
/// Apple's page gives to another platform, and the change a person sees has to be enough without it.
struct HapticsGallery: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: HapticGalleryNote.device)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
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
                    Text(verbatim: "The module's own patterns")
                } footer: {
                    Text(verbatim: HapticGalleryNote.engine)
                }
            }
            .navigationTitle(Text(verbatim: "Haptics Gallery"))
            #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                // The gallery changes nothing, so it has nothing to confirm. See the Close button in `AboutView.swift`.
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

/// One system haptic: a button that plays it, with the line that says when to use it and where it plays.
private struct HapticRow: View {
    let haptic: Haptic
    @State private var plays = 0

    var body: some View {
        Button {
            plays += 1
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: haptic.title)
                    .font(.headline)
                Text(verbatim: haptic.use)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                Text(verbatim: HapticGalleryNote.platforms(of: haptic))
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .haptic(haptic, trigger: plays)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: "Plays this haptic"))
    }
}

/// One pattern of `App/Haptics`, played once by a tap.
private struct PatternRow: View {
    let pattern: HapticPattern
    @Environment(\.hapticStrength) private var strength

    var body: some View {
        Button {
            HapticEngine.shared.play(pattern, strength: strength)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: pattern.rawValue)
                    .font(.headline)
                Text(verbatim: pattern.use)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                if pattern.hasSound {
                    Text(verbatim: "Has a sound.")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: "Plays this pattern"))
    }
}

/// A pattern that follows a drag. Drag across the strip: Ramp grows from left to right, and Texture is rough while the
/// finger moves and silent while it rests.
private struct LivePatternRow: View {
    let pattern: HapticPattern
    @Environment(\.hapticStrength) private var strength
    @State private var isDragging = false
    @State private var last: (x: CGFloat, time: Date)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: pattern.rawValue)
                .font(.headline)
            Text(verbatim: pattern.use)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            GeometryReader { proxy in
                Capsule()
                    .fill(isDragging ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(height: 44)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { drag in move(to: drag.location.x, width: proxy.size.width) }
                            .onEnded { _ in
                                isDragging = false
                                last = nil
                                HapticEngine.shared.endLive()
                            }
                    )
            }
            .frame(height: 44)
            .accessibilityLabel(Text(verbatim: "Drag to feel \(pattern.rawValue)"))
        }
    }

    private func move(to x: CGFloat, width: CGFloat) {
        let engine = HapticEngine.shared
        if !isDragging {
            isDragging = true
            engine.beginLive(pattern, strength: strength)
        }
        let now = Date()
        // Points per second, from the last two positions. A drag across the strip in half a second is about 1 on this scale.
        let speed = last.map { abs(x - $0.x) / max(now.timeIntervalSince($0.time), 0.001) / max(width, 1) * 0.5 } ?? 0
        last = (x, now)
        switch pattern {
        case .ramp: engine.updateLive(intensity: x / max(width, 1), sharpness: x / max(width, 1) - 0.5)
        default: engine.updateLive(intensity: speed, sharpness: 0)
        }
    }
}

/// A dial with ten detents.
private struct DialRow: View {
    @State private var value = 0.5

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "Dial")
                    .font(.headline)
                Text(verbatim: "Ticks at each of ten detents and stops softly at either end.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
            Spacer()
            HapticDial(value: $value, ticks: 10) { Text(verbatim: "Dial") }
        }
    }
}

/// A slider with four detents, a texture under the thumb, and a soft stop at each end.
private struct SliderRow: View {
    @State private var value = 0.5

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "Slider")
                .font(.headline)
            Text(verbatim: "Ticks at four detents, a texture that follows the speed, and a soft stop at each end.")
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            Slider(value: $value, in: 0...1) { Text(verbatim: "Slider") }
                .hapticSlider(value: value, in: 0...1, ticks: 4)
        }
    }
}

/// Apple's own example of canvas feedback: a square dragged over gridlines plays `.snapped` as it lines up with one. An
/// Apple Pencil Pro on a compatible iPad answers it (Apple, "Playing haptic feedback in your app", read 2026-12-15).
private struct SnapRow: View {
    @State private var offset = CGSize.zero
    @State private var origin = CGSize.zero
    @State private var isAligned = false
    private let grid = 40.0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: "Snap")
                .font(.headline)
            Text(verbatim: "Drag the square across the lines. It plays Snapped as it lines up with one.")
                .font(.subheadline)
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
                            .onEnded { _ in origin = offset }
                    )
                    .haptic(.snapped, trigger: isAligned) { old, new in !old && new }
            }
            .frame(height: 160)
            .clipShape(Rectangle())
            .accessibilityLabel(Text(verbatim: "A square to drag across gridlines"))
        }
    }

    /// Whether a position is within 3 points of a gridline.
    private func lines(up position: Double) -> Bool {
        let remainder = position.truncatingRemainder(dividingBy: grid)
        return min(abs(remainder), abs(grid - abs(remainder))) < 3
    }
}

/// The words of the gallery, and how it groups the moments.
enum HapticGalleryNote {
    static let groups: [(title: String, haptics: [Haptic])] = [
        ("The outcome of a task", [.succeeded, .warned, .failed]),
        ("A value moving through steps", [.picked, .switchedOn, .switchedOff, .reachedMinimum, .reachedMaximum]),
        ("A value crossing a threshold", [.rose, .fell]),
        ("An activity", [.started, .stopped]),
        ("A drag or a drawing", [.snapped, .levelChanged, .pathCompleted]),
        ("Two things meeting", [.bumped, .bumpedLight, .bumpedMedium, .bumpedHeavy, .bumpedRigid, .bumpedSolid, .bumpedSoft]),
        ("A control pressed and let go", [.pressedButton, .pressedIconButton, .pressedSlider, .pressedToggle, .pressedTab, .releasedSlider]),
    ]

    /// What this device does with the rows, by what it is. Sources: Apple's Core Haptics page, which lists iPad as a
    /// device that does not support haptics, and Apple's Playing haptics page, which says an Apple Pencil Pro and some
    /// trackpads can play haptics on certain iPad models (both read 2026-12-15).
    static var device: String {
        switch HapticDevice.current {
        case .phone:
            "This iPhone plays the rows that say iOS. A row for another platform plays nothing here."
        case .pad:
            "An iPad has no haptic motor, so nothing here is felt on the iPad itself. An Apple Pencil Pro and some trackpads can play haptics when connected to certain iPad models."
        case .mac:
            "A Mac plays the rows that say macOS on a Force Touch trackpad, while a finger is on it."
        }
    }

    /// What this device's haptic engine can do with the patterns.
    static var engine: String {
        HapticEngine.shared.isSupported
            ? "This device has a haptic engine, so each pattern plays. The two with a strip play while you drag."
            : "This device has no haptic engine, so a pattern plays nothing here, and the app has to work without it."
    }

    static func platforms(of haptic: Haptic) -> String {
        let order: [(Haptic.Platform, String)] = [(.iOS, "iOS"), (.macOS, "macOS"), (.watchOS, "watchOS"), (.visionOS, "visionOS")]
        let names = order.filter { haptic.plays.contains($0.0) }.map(\.1).formatted(.list(type: .and))
        return haptic.playsHere ? "Plays on \(names)." : "Plays on \(names) only. Nothing plays here."
    }
}
#endif
#endif
