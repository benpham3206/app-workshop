#if MODULE_MASCOT
import SwiftUI

/// Dew is the starter's placeholder mascot. Replace it with your own character.
/// The release check lists it until you do.
struct MascotArt: View {
    let mood: MascotMood
    var dew = Dew()

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let eyeColor = Color(red: 11.0 / 255, green: 16.0 / 255, blue: 38.0 / 255)  // allow adaptive-color: Dew's eyes keep their navy in every appearance.
    private let blushColor = Color(red: 1, green: 122.0 / 255, blue: 168.0 / 255)  // allow adaptive-color: Dew's cheeks keep their pink in every appearance.

    private var dark: Bool { colorScheme == .dark }
    private var rim: Color { dark ? .white : .black }
    private var rimOpacity: Double {
        colorSchemeContrast == .increased ? 0.55 : (dark ? 0.38 : 0.20)
    }

    var body: some View {
        GeometryReader { box in
            let scale = min(box.size.width, box.size.height) / 72
            let diameter = 72 * 0.94 * scale
            let stretch = 1 + dew.stretch
            let squash = 1 + min(0.4, max(-0.4, dew.squash * 0.035))
            let tilt = Angle.radians(atan2(dew.velocity.y, dew.velocity.x))
            ZStack {
                ForEach(dew.droplets) { drop in
                    droplet(drop, scale: scale)
                }
                if dew.form > 0.01 {
                    orb(diameter)
                        .scaleEffect(cbrt(dew.form))
                        .rotationEffect(-tilt)
                        .scaleEffect(x: stretch, y: 1 / sqrt(stretch))
                        .rotationEffect(tilt)
                        .scaleEffect(x: 1 / sqrt(squash), y: squash)
                        .offset(x: dew.position.x * scale, y: dew.position.y * scale)
                }
                ForEach(dew.sparks) { spark in
                    sparkle(spark, scale: scale)
                }
                if let progress = dew.sleepSymbol {
                    Text(verbatim: "z")
                        .themeFont(.caption, weight: .semibold)
                        .foregroundStyle(Color.accentColor)
                        .opacity(sin(.pi * progress))
                        .offset(x: diameter * (0.37 + 0.16 * progress), y: -diameter * (0.37 + 0.28 * progress))
                }
            }
            .frame(width: box.size.width, height: box.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func orb(_ size: CGFloat) -> some View {
        let face = dew.face(for: mood)
        let asleep = dew.motion == .sleep
        let love = face == .pleased && dew.playMood == .love
        let frost = dew.frost
        let glow = face.glow * (asleep ? 0.52 : 1) * (1 - frost * 0.55)
        let frostAngle = atan2(dew.frostOrigin.y, dew.frostOrigin.x)
        let frostStart = UnitPoint(x: 0.5 + cos(frostAngle) * 0.5, y: 0.5 + sin(frostAngle) * 0.5)
        let frostEnd = UnitPoint(x: 1 - frostStart.x, y: 1 - frostStart.y)

        return ZStack {
            Circle()
                .fill(.white.opacity(dark ? 0.1 : 0.24))
            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: .white.opacity(colorSchemeContrast == .increased ? 0.98 : 0.90), location: 0),
                            .init(color: .white.opacity(0.77), location: 0.40),
                            .init(color: .white.opacity(0.26), location: 0.75),
                            .init(color: .clear, location: 1),
                        ], center: .center, startRadius: 0, endRadius: size * 0.51))
            Circle()
                .fill(
                    RadialGradient(
                        colors: [.accentColor, .accentColor.opacity(0.5), .accentColor.opacity(0)],
                        center: UnitPoint(x: 0.5, y: 0.60), startRadius: 0, endRadius: size * 0.49
                    )
                )
                .hueRotation(.degrees(dew.partyHue))
                .opacity(dew.isPartying ? min(0.72, glow * 1.35) : glow)
            Circle()
                .fill(
                    RadialGradient(
                        colors: [blushColor, blushColor.opacity(0)],
                        center: .center, startRadius: 0, endRadius: size * 0.42)
                )
                .opacity(love ? 0.43 : 0)
            Circle()
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(frost * 0.54), location: 0),
                            .init(color: .white.opacity(frost * 0.34), location: frost * 0.65),
                            .init(color: .white.opacity(frost * 0.19), location: frost),
                        ], startPoint: frostStart, endPoint: frostEnd))
            Circle()
                .inset(by: size * 0.022)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(dark ? 0.70 : 0.94),
                            .clear,
                            .white.opacity(dark ? 0.34 : 0.60),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: size * 0.022)
            Circle()
                .strokeBorder(rim.opacity(rimOpacity), lineWidth: size * 0.016)
            Circle()
                .inset(by: size * 0.019)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            rim.opacity(frost * (dark ? 0.28 : 0.16)),
                            rim.opacity(frost * (dark ? 0.10 : 0.053)),
                            .white.opacity(frost * 0.24),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: size * 0.05)
            Ellipse()
                .fill(
                    LinearGradient(
                        colors: [
                            .white.opacity(0.88),
                            .white.opacity(0.12),
                        ], startPoint: .top, endPoint: .bottom)
                )
                .frame(width: size * 0.33, height: size * 0.105)
                .rotationEffect(.degrees(-31))
                .offset(x: -size * 0.225, y: -size * 0.28)
                .opacity(1 - frost * 0.52)
            ripples(size)
            ZStack {
                cheek(size, side: -1, face: face, love: love)
                cheek(size, side: 1, face: face, love: love)
                eye(size, side: -1, face: face)
                eye(size, side: 1, face: face)
            }
            .animation(reduceMotion || asleep ? nil : Theme.animation, value: face)
            .scaleEffect(mood == .resting && dew.playMood == .dizzy ? 0.82 : 1)
            .rotation3DEffect(.radians(dew.spin), axis: (x: 0, y: 1, z: 0), perspective: 0)
            .offset(x: dew.look.x * size * 0.082, y: dew.look.y * size * 0.059)
        }
        .frame(width: size, height: size)
    }

    private func eye(_ size: CGFloat, side: CGFloat, face: MascotMood) -> some View {
        let smile = face == .pleased ? 1.0 : 0.0
        let asleep = dew.motion == .sleep && face == .resting
        let openness = asleep ? 0.06 : face.openness * dew.blink
        let width = size * 0.191
        let frost = dew.frost

        return DewEye(openness: openness, smile: smile)
            .fill(eyeColor.opacity(0.97 - frost * 0.36))
            .frame(width: width, height: size * 0.228)
            .overlay {
                Circle()
                    .fill(.white)
                    .frame(width: size * 0.033, height: size * 0.033)
                    .offset(x: width * 0.085, y: -size * 0.044 * openness)
                    .opacity((1 - smile) * min(1, openness * 2) * (1 - frost * 0.60))
            }
            .rotationEffect(.degrees(face == .sorry ? -Double(side) * 15 : 0))
            .offset(x: size * side * 0.132, y: size * (face == .sorry || asleep ? 0.067 : -0.037))
    }

    private func cheek(_ size: CGFloat, side: CGFloat, face: MascotMood, love: Bool) -> some View {
        Ellipse()
            .fill(blushColor.opacity((love ? 0.93 : face.blush) * (1 - dew.frost * 0.40)))
            .frame(width: size * 0.137, height: size * 0.070)
            .offset(x: size * side * 0.231, y: size * (face == .sorry ? 0.164 : 0.116))
    }

    private func ripples(_ size: CGFloat) -> some View {
        ZStack {
            ForEach(dew.ripples, id: \.id) { ripple in
                let progress = min(1, (dew.elapsed - ripple.began) / 0.85)
                let radius = size * (0.04 + progress * 0.90)
                let opacity = (1 - progress) * ripple.strength
                Circle()
                    .stroke(rim.opacity(0.23 * opacity), lineWidth: size * 0.032)
                    .overlay {
                        Circle().stroke(.white.opacity(0.76 * opacity), lineWidth: size * 0.014)
                    }
                    .frame(width: radius * 2, height: radius * 2)
                    .offset(x: ripple.origin.x * size / 2, y: ripple.origin.y * size / 2)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private func sparkle(_ spark: Dew.Spark, scale: CGFloat) -> some View {
        let color =
            switch spark.id % 3 {
            case 0: Color.white
            case 1: Color.accentColor
            default: blushColor
            }
        return Capsule()  // allow theme-shape: The capsule is part of the mascot artwork.
            .fill(color)
            .frame(width: spark.size * scale, height: spark.size * scale * 1.65)
            .rotationEffect(.radians(Double(spark.id % 8) + spark.age * 6))
            .opacity(min(1, (spark.lifetime - spark.age) * 2.5))
            .offset(x: spark.position.x * scale, y: spark.position.y * scale)
    }

    private func droplet(_ drop: Dew.Droplet, scale: CGFloat) -> some View {
        let diameter = 2 * drop.radius * scale
        let stretch = 1 + min(0.5, hypot(drop.velocity.x, drop.velocity.y) / 940)
        return Circle()
            .fill(
                RadialGradient(
                    colors: [.white, .accentColor.opacity(0.54), .white.opacity(0.37)],
                    center: .topLeading, startRadius: 0, endRadius: diameter)
            )
            .overlay { Circle().strokeBorder(rim.opacity(rimOpacity), lineWidth: diameter * 0.04) }
            .frame(width: diameter, height: diameter)
            .scaleEffect(x: stretch, y: 1 / sqrt(stretch))
            .rotationEffect(.radians(atan2(drop.velocity.y, drop.velocity.x)))
            .offset(x: drop.position.x * scale, y: drop.position.y * scale)
    }
}

extension MascotMood {
    fileprivate var openness: CGFloat {
        switch self {
        case .resting, .pleased: 1
        case .working: 0.65
        case .sorry: 0.78
        }
    }

    fileprivate var blush: Double {
        switch self {
        case .resting: 0.54
        case .working: 0.42
        case .pleased: 0.77
        case .sorry: 0.45
        }
    }

    fileprivate var glow: Double {
        switch self {
        case .resting: 0.48
        case .working: 0.58
        case .pleased: 0.64
        case .sorry: 0.27
        }
    }
}

/// One rounded stroke bends from an open eye into an upward arc.
private nonisolated struct DewEye: Shape {
    var openness: CGFloat
    var smile: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(openness, smile) }
        set {
            openness = newValue.first
            smile = newValue.second
        }
    }

    func path(in box: CGRect) -> Path {
        let closed = (1 - openness) * (1 - openness)
        let reach = box.width * (0.27 * smile + 0.14 * closed * (1 - smile))
        let halfHeight = box.height * 0.235 * openness * (1 - smile)
        let ends = box.midY + box.height * 0.13 * smile
        let crown = box.midY - box.height * 0.49 * smile
        let thickness = box.width * (0.45 - 0.14 * smile) * (0.37 + 0.63 * max(openness, smile))

        var line = Path()
        line.move(to: CGPoint(x: box.midX - reach, y: ends - halfHeight))
        line.addQuadCurve(
            to: CGPoint(x: box.midX + reach, y: ends + halfHeight),
            control: CGPoint(x: box.midX, y: crown)
        )
        return line.strokedPath(StrokeStyle(lineWidth: thickness, lineCap: .round))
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
#endif
