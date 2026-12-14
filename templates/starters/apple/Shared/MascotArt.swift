import SwiftUI

/// The starter's placeholder mascot: a round face in the accent color. Replace this file with
/// your own character. `make release-check` lists it until you do.
///
/// It is built from flat layers, back to front, the way an app icon is: a body, the light on
/// the body, and a face. Only the face changes with the mood, so the character stays the same
/// one in every mood. Keep that when you draw your own, and give each mood its own picture:
/// one image set for each case of `MascotMood`, or one vector with a part that moves.
struct MascotArt: View {
    let mood: MascotMood

    var body: some View {
        GeometryReader { box in
            let unit = min(box.size.width, box.size.height) / 10
            ZStack {
                Circle()
                    .fill(Color.accentColor.gradient)
                Ellipse()
                    .fill(.white.opacity(0.22))
                    .frame(width: unit * 5, height: unit * 2.4)
                    .offset(x: -unit * 0.8, y: -unit * 2.8)
                HStack(spacing: unit * 1.8) {
                    eye(unit)
                    eye(unit)
                }
                .offset(y: -unit * 0.4)
                Mouth(curve: mood.mouth)
                    .stroke(.white, style: StrokeStyle(lineWidth: unit * 0.55, lineCap: .round))
                    .frame(width: unit * 3, height: unit * 1.2)
                    .offset(y: unit * 1.9)
            }
            .scaleEffect(mood == .pleased ? 1.06 : 1)
            .frame(width: box.size.width, height: box.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func eye(_ unit: Double) -> some View {
        Capsule()
            .fill(.white)
            .frame(width: unit, height: unit * mood.eye)
    }
}

private extension MascotMood {
    /// The eye's height, in tenths of the face: open when resting, narrowed in a smile.
    var eye: Double {
        switch self {
        case .resting: 1.5
        case .working: 1.0
        case .pleased: 0.45
        case .sorry: 1.5
        }
    }

    /// From -1, a frown, to 1, a wide smile.
    var mouth: Double {
        switch self {
        case .resting: 0.45
        case .working: 0
        case .pleased: 1
        case .sorry: -0.6
        }
    }
}

/// A mouth as one curve, so a change of mood bends it instead of swapping it.
/// SwiftUI may draw a shape off the main thread, so the type is not tied to the main actor.
private nonisolated struct Mouth: Shape {
    var curve: Double

    var animatableData: Double {
        get { curve }
        set { curve = newValue }
    }

    func path(in box: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: box.minX, y: box.midY))
        path.addQuadCurve(to: CGPoint(x: box.maxX, y: box.midY),
                          control: CGPoint(x: box.midX, y: box.midY + box.height * curve))
        return path
    }
}

#Preview {
    HStack {
        ForEach(MascotMood.allCases, id: \.self) { mood in
            MascotArt(mood: mood).frame(width: 72, height: 72)
        }
    }
    .padding()
}
