#if MODULE_HAPTICS
#if DEBUG
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct HapticMixer: View {
    @Environment(\.hapticStrength) private var appStrength
    @State private var moment = Haptic.succeeded
    @State private var strength = 1.0
    @State private var length = 1.0
    @State private var count = 1
    @State private var gap = 0.0
    @State private var reverse = false
    @State private var sharpness = 0.0
    @State private var fade = 0.0
    @State private var grain = 0.0
    @State private var copied = false
    @State private var playFailed = false

    private var feel: Feel {
        let base = moment.feel.stretched(by: length).grained(rate: grain)
            .sharpened(by: sharpness).softenedEdges(by: fade).scaled(by: strength)
        return (reverse ? base.reversed() : base).repeated(count, gap: gap)
    }

    var body: some View {
        let feel = feel
        Form {
            Picker(selection: $moment) {
                ForEach(Haptic.allCases) { Text(verbatim: $0.title).tag($0) }
            } label: {
                Text(verbatim: "Start from")
            }
            HapticShape(feel: feel)
                .frame(height: 88)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "Pattern shape"))
                .accessibilityValue(Text(verbatim: "\(feel.length.formatted(.number.precision(.fractionLength(0)))) milliseconds"))
            Section {
                slider("Strength", $strength, in: 0...1, step: 0.05)
                slider("Length multiplier", $length, in: 0.5...2, step: 0.05)
                Stepper(value: $count, in: 1...4) { Text(verbatim: "Count \(count)") }
                slider("Gap between copies in milliseconds", $gap, in: 0...240, step: 5)
                    .disabled(count == 1)
                Toggle(isOn: $reverse) { Text(verbatim: "Reverse direction") }
                slider("Sharpness", $sharpness, in: -0.5...0.5, step: 0.05)
                slider("Body fade", $fade, in: 0...1, step: 0.05)
                    .disabled(!moment.feel.pulses.contains { $0.kind == .body })
                slider("Grain taps per second", $grain, in: 0...45, step: 1)
            }
            Section {
                Button {
                    playFailed = !HapticEngine.shared.play(feel, strength: appStrength)
                } label: {
                    Text(verbatim: "Play")
                }
                .disabled(!HapticEngine.shared.isSupported || appStrength <= 0 || strength == 0)
                Button {
                    copy()
                } label: {
                    Text(verbatim: copied ? "Copied" : "Copy Swift")
                }
                if !HapticEngine.shared.isSupported {
                    Text(verbatim: "Playback requires Core Haptics on iPhone.")
                } else if appStrength <= 0 {
                    Text(verbatim: "Haptic Strength is Off.")
                } else if playFailed {
                    Text(verbatim: "The haptic engine could not play this pattern.")
                }
            }
            .phaseMotion(value: playFailed)
        }
        .navigationTitle(Text(verbatim: "Mixer"))
        .onChange(of: feel) {
            copied = false
            playFailed = false
        }
    }

    /// The name and value stand above the slider, because iOS does not draw a slider's label.
    private func slider(_ title: String, _ value: Binding<Double>, in range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading) {
            LabeledContent {
                Text(value.wrappedValue, format: .number.precision(.fractionLength(0...2)))
            } label: {
                Text(verbatim: title)
            }
            .accessibilityHidden(true)
            Slider(value: value, in: range, step: step) { Text(verbatim: title) }
                .labelsHidden()
        }
    }

    private func copy() {
        func number(_ value: Double) -> String {
            String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        var line = "let feel = Haptic.\(moment).feel.stretched(by: \(number(length))).grained(rate: \(number(grain)))"
        line += ".sharpened(by: \(number(sharpness))).softenedEdges(by: \(number(fade))).scaled(by: \(number(strength)))"
        if reverse { line += ".reversed()" }
        line += ".repeated(\(count), gap: \(number(gap)))"
        #if os(iOS)
        UIPasteboard.general.string = line
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(line, forType: .string)
        #endif
        copied = true
    }
}

private struct HapticShape: View {
    let feel: Feel

    var body: some View {
        Canvas { context, size in
            let scale = max(feel.length, 1)
            let floor = size.height - 2
            func point(_ time: Double, _ strength: Double) -> CGPoint {
                CGPoint(x: 2 + time / scale * (size.width - 4), y: floor - strength * (floor - 2))
            }
            var axis = Path()
            axis.move(to: point(0, 0))
            axis.addLine(to: point(scale, 0))
            context.stroke(axis, with: .color(.secondary))
            let fades = feel.motorFades
            for pulse in feel.pulses {
                var shape = Path()
                shape.move(to: point(pulse.start, 0))
                switch pulse.kind {
                case .tap:
                    let fade = fades.first { pulse.start >= $0.start && pulse.start < $0.end }
                    let gain = fade.map { $0.from + ($0.to - $0.from) * (pulse.start - $0.start) / ($0.end - $0.start) } ?? 1
                    shape.addLine(to: point(pulse.start, pulse.strength * gain))
                case .body:
                    shape.addLine(to: point(pulse.start, pulse.strength * pulse.gain(at: pulse.start)))
                    shape.addLine(to: point(pulse.start + pulse.fadeIn, pulse.strength))
                    shape.addLine(to: point(pulse.end - pulse.fadeOut, pulse.strength))
                    shape.addLine(to: point(pulse.end, pulse.strength * pulse.gain(at: pulse.end)))
                    shape.addLine(to: point(pulse.end, 0))
                case .tone: continue
                }
                context.stroke(shape, with: .color(.accentColor), lineWidth: 2)
            }
        }
    }
}
#endif
#endif
