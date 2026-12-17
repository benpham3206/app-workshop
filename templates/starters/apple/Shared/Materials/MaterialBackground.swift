import SwiftUI

// Where the product's material is drawn. It goes behind a screen with room to spare: the empty list, and the first run
// on iPhone and iPad. It is never behind text. The empty list's material is cut away around each view that says
// `clearsMaterial()`, and the first run gives its text a plain ground. So text sits on the same pixels as it would
// with no material, and its contrast is the same.
//
// The background stays plain with Reduce Transparency, Increase Contrast, an accessibility text size, or Low Power
// Mode on, and on Apple Watch, where SwiftUI has no shaders. Low Power Mode is read when the screen appears.

extension View {
    /// Fills the space offered and draws the material behind this view, cut away around each view inside it that says `clearsMaterial()`.
    /// If no view says so, nothing is drawn, because nothing tells where the text is. Pass `layers` for a screen
    /// with a feel of its own.
    func materialBackground(_ isShown: Bool = true, layers: [TextureLayer] = Product.material) -> some View {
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
    func materialPage() -> some View {
        modifier(MaterialPage())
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
}

private nonisolated struct Clearings: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []

    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value += nextValue()
    }
}

#if os(iOS) || os(macOS)
/// The layers of a material, drawn one over another with nothing behind them.
struct MaterialView: View {
    let layers: [TextureLayer]
    var text = Color.primary
    var accent = Color.accentColor

    var body: some View {
        ZStack {
            ForEach(layers.indices, id: \.self) { index in
                let layer = layers[index]
                Rectangle()
                    .fill(layer.ink == .text ? text : accent)
                    .colorEffect(shader(for: layer.texture))
                    .opacity(layer.strength)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func shader(for texture: TextureLayer.Texture) -> Shader {
        switch texture {
        case .grain(let size):
            ShaderLibrary.grainTexture(.float(size))
        case .cloud(let size, let stretch, let angle):
            ShaderLibrary.cloudTexture(.float(size), .float(stretch), .float(angle))
        case .lines(let spacing, let width, let angle):
            ShaderLibrary.linesTexture(.float(spacing), .float(width), .float(angle))
        case .dots(let spacing, let diameter, let angle, let wave):
            ShaderLibrary.dotsTexture(.float(spacing), .float(diameter), .float(angle), .float(wave))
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
            halo.addFilter(.blur(radius: 12))
            for clearing in clearings {
                // A soft halo around the text, then a solid core over it, so that no ink at all is left under a letter.
                halo.fill(Path(roundedRect: clearing.insetBy(dx: -18, dy: -18), cornerRadius: 28), with: solid)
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
    let layers: [TextureLayer]
    private var room = MaterialRoom()

    init(isShown: Bool, layers: [TextureLayer]) {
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
    private var room = MaterialRoom()
    private var isDrawn: Bool { !Product.material.isEmpty && room.isThere }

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
