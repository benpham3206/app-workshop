import SwiftUI

// Where the product's material is drawn. It goes behind a screen with room to spare: the empty list, and the first run
// on iPhone and iPad. It is never behind text. The empty list's material is cut away around each view that says
// `clearsMaterial()`, so that text sits on the plain page. The first run's rows are opaque, and its other text gets a
// plain ground. A material with a finish leaves the first run plain: its textures are there to be lit, and are loud
// by themselves.
//
// The background stays plain with Reduce Transparency, Increase Contrast, an accessibility text size, or Low Power
// Mode on, and on Apple Watch, where SwiftUI has no shaders. Low Power Mode is read when the screen appears.

extension View {
    /// Fills the space offered and draws the material behind this view, cut away around each view inside it that says `clearsMaterial()`.
    /// If no view says so, nothing is drawn, because nothing tells where the text is. Pass `layers` for a screen
    /// with a feel of its own.
    func materialBackground(_ isShown: Bool = true, layers: [MaterialLayer] = Product.material) -> some View {
        #if os(iOS) || os(macOS)
        modifier(MaterialBehind(isShown: isShown, layers: layers))
        #else
        self
        #endif
    }

    /// Keeps the material out from behind this view. Put it on each piece of text drawn over a material.
    func clearsMaterial() -> some View {
        anchorPreference(key: Clearings.self, value: .bounds) { [$0] }
    }

    #if os(iOS)
    /// Draws the material behind a grouped form. The form's rows are opaque. Text that stands on the bare page takes
    /// `Color.materialClearing` as its background.
    func materialPage(_ showsMaterial: Bool = true) -> some View {
        modifier(MaterialPage(showsMaterial: showsMaterial))
    }
    #endif
}

extension Color {
    /// The plain page behind text on a material page, and nothing on any other. A view reads `isOnMaterialPage` itself
    /// and passes it in, because a list row's background may be drawn outside the environment around the list.
    static func materialClearing(_ isOnMaterialPage: Bool) -> Color {
        #if os(iOS)
        isOnMaterialPage ? Color(.systemGroupedBackground) : .clear
        #else
        .clear
        #endif
    }
}

extension EnvironmentValues {
    @Entry var isOnMaterialPage = false
    /// How far the surface is tipped, from -1 to 1 each way, for a foil finish. Nothing in the app sets it: bind it to
    /// a drag, a pointer, or the device's motion. It is ignored with Reduce Motion.
    @Entry var materialTilt = CGSize.zero
}

private nonisolated struct Clearings: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []

    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value += nextValue()
    }
}

#if os(iOS) || os(macOS)
/// The layers of a material, applied in order with nothing behind them.
struct MaterialView: View {
    let layers: [MaterialLayer]
    var text = Color.primary
    var accent = Color.accentColor
    @Environment(\.self) private var environment
    @Environment(\.materialTilt) private var tilt
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        // A finish changes everything before it, so the list is folded into one view and not stacked side by side.
        layers.reduce(AnyView(Color.clear)) { below, layer in applied(layer, to: below) }
            // A layer effect also draws into the margin it samples from.
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The product's own accent where it names one, so the ink matches its buttons.
    private var productAccent: Color { Theme.palette(in: environment)?.color(\.accent) ?? accent }

    private func applied(_ layer: MaterialLayer, to below: AnyView) -> AnyView {
        switch layer {
        case .texture(let texture, let ink, let strength):
            AnyView(
                below.overlay {
                    // The opacity is part of the ink, not of the view. SwiftUI moves the view opacity of a lone
                    // texture above a later layer effect, which faded the whole finished material.
                    Rectangle()
                        .fill((ink == .text ? text : productAccent).opacity(strength))
                        .colorEffect(shader(for: texture))
                })
        case .finish(let finish, let strength):
            // The farthest a finish reads: a screen's curve, fringe, and glow together.
            AnyView(below.compositingGroup().layerEffect(shader(for: finish, strength: strength), maxSampleOffset: CGSize(width: 64, height: 64)))
        }
    }

    private func shader(for texture: MaterialLayer.Texture) -> Shader {
        switch texture {
        case .grain(let size):
            ShaderLibrary.grainTexture(.float(size))
        case .cloud(let size, let stretch, let angle):
            ShaderLibrary.cloudTexture(.float(size), .float(stretch), .float(angle))
        case .lines(let spacing, let width, let angle):
            ShaderLibrary.linesTexture(.float(spacing), .float(width), .float(angle))
        case .dots(let spacing, let diameter, let angle, let wave):
            ShaderLibrary.dotsTexture(.float(spacing), .float(diameter), .float(angle), .float(wave))
        case .cells(let size, let bevel):
            ShaderLibrary.cellsTexture(.float(size), .float(bevel))
        case .waves(let size, let angle, let bend):
            ShaderLibrary.wavesTexture(.float(size), .float(angle), .float(bend))
        }
    }

    private func shader(for finish: MaterialLayer.Finish, strength: Double) -> Shader {
        switch finish {
        case .light(let sun, let angle, let depth, let gloss):
            ShaderLibrary.lightFinish(.boundingRect, .float(sun), .float(angle), .float(depth), .float(gloss), .float(strength))
        case .foil(let pitch, let angle, let depth, let gloss):
            ShaderLibrary.foilFinish(
                .boundingRect, .float(pitch), .float(angle), .float(depth), .float(gloss),
                .float2(reducesMotion ? .zero : tilt), .float(strength))
        case .screen(let curve, let fringe, let lines, let glow):
            ShaderLibrary.screenFinish(.boundingRect, .float(curve), .float(fringe), .float(lines), .float(glow), .float(strength))
        }
    }
}

/// Lets the material show except over `clearings`, and fades it out toward the edges so that it has no hard border.
struct MaterialMask: View {
    let clearings: [CGRect]

    var body: some View {
        Canvas { context, size in
            let solid = GraphicsContext.Shading.color(.white)  // allow adaptive-color: a mask reads only the alpha.
            var field = context
            field.addFilter(.blur(radius: 12))
            field.fill(Path(CGRect(origin: .zero, size: size).insetBy(dx: 16, dy: 16)), with: solid)

            var hole = context
            hole.blendMode = .destinationOut
            var halo = hole
            halo.addFilter(.blur(radius: 15))
            for clearing in clearings {
                // A soft halo around the text, then a solid core over it, so that no ink at all is left under a letter.
                // The halo reaches twice its blur past the text, so a strong material shows no box around the core.
                halo.fill(Path(roundedRect: clearing.insetBy(dx: -30, dy: -30), cornerRadius: 30), with: solid)
                hole.fill(Path(roundedRect: clearing.insetBy(dx: -4, dy: -4), cornerRadius: 4), with: solid)
            }
        }
    }
}

/// Whether this person's settings leave room for a material.
private struct MaterialRoom: DynamicProperty {
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var textSize
    /// Read once, so that the background does not change under a screen the person is looking at.
    @State private var savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var isThere: Bool {
        !reducesTransparency && contrast != .increased && !textSize.isAccessibilitySize && !savesPower
    }
}

private struct MaterialBehind: ViewModifier {
    let isShown: Bool
    let layers: [MaterialLayer]
    private var room = MaterialRoom()

    init(isShown: Bool, layers: [MaterialLayer]) {
        self.isShown = isShown
        self.layers = layers
    }

    func body(content: Content) -> some View {
        // A message is only as tall as its words, and the material is for the room around them.
        content.frame(maxWidth: .infinity, maxHeight: .infinity).backgroundPreferenceValue(Clearings.self) { anchors in
            if isShown, room.isThere, !anchors.isEmpty {
                GeometryReader { proxy in
                    MaterialView(layers: layers)
                        .mask { MaterialMask(clearings: anchors.map { proxy[$0] }) }
                }
            }
        }
    }
}

#if os(iOS)
private struct MaterialPage: ViewModifier {
    let showsMaterial: Bool
    private var room = MaterialRoom()
    private var isDrawn: Bool { showsMaterial && !Product.material.isEmpty && Product.material.allSatisfy(\.isTexture) && room.isThere }

    func body(content: Content) -> some View {
        content
            .environment(\.isOnMaterialPage, isDrawn)
            .scrollContentBackground(isDrawn ? .hidden : .automatic)
            .background {
                if isDrawn {
                    ZStack {
                        Color(.systemGroupedBackground)
                        MaterialView(layers: Product.material)
                    }
                    .ignoresSafeArea()
                }
            }
    }
}
#endif
#endif
