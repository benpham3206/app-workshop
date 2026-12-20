import SwiftUI

enum Theme {
    enum Layout {
        case split, sidebar, tabs, canvas, feed
    }

    enum ButtonAppearance {
        case native, filled, outline
    }

    enum Motion {
        case gentle, spring, quick, none
    }

    enum Haptics {
        case system, custom, off
    }

    nonisolated struct Palette: Sendable {
        let page, surface, line, quiet, text, accent: UInt32

        func color(_ role: KeyPath<Palette, UInt32>) -> Color {
            let hex = self[keyPath: role]
            return Color(
                red: Double((hex >> 16) & 255) / 255,
                green: Double((hex >> 8) & 255) / 255,
                blue: Double(hex & 255) / 255)
        }

        var accentLabel: Color {
            func linear(_ shift: UInt32) -> Double {
                let channel = Double((accent >> shift) & 255) / 255
                return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
            return luminance > 0.179 ? .black : .white  // allow adaptive-color: the fill determines the label.
        }
    }

    static let target: CGFloat = 44
    static var spacing: CGFloat { Product.themeSpacing }
    static func gap(_ base: CGFloat) -> CGFloat { base * Product.themeGapFactor }
    #if os(macOS)
    static var windowMaterial: Material { .regularMaterial }
    #endif

    static var inset: CGFloat { max(16, spacing) }
    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Product.themeRadius) }

    static var animation: Animation? {
        switch Product.themeMotion {
        case .gentle: .easeInOut(duration: 0.22)
        case .spring: .snappy(duration: 0.28)
        case .quick: .easeOut(duration: 0.16)
        case .none: nil
        }
    }

    nonisolated static func palette(in environment: EnvironmentValues) -> Palette? {
        let base = environment.colorScheme == .dark ? 1 : 0
        let offset = environment.colorSchemeContrast == .increased ? 2 : 0
        return Product.themeColors?[base + offset]
    }
}

struct ThemeColor: ShapeStyle {
    let color: @Sendable (Theme.Palette) -> Color
    let fallback: Color

    func resolve(in environment: EnvironmentValues) -> Color {
        Theme.palette(in: environment).map(color) ?? fallback
    }

    static let page = Self(color: { $0.color(\.page) }, fallback: .clear)
    static let surface = Self(color: { $0.color(\.surface) }, fallback: .clear)
    static let text = Self(color: { $0.color(\.text) }, fallback: .primary)
    static let systemQuiet = Self(color: { _ in .secondary }, fallback: .secondary)
    static let quiet = Self(color: { $0.color(\.quiet) }, fallback: .secondary)
    static let line = Self(color: { $0.color(\.line) }, fallback: .secondary)
    static let accent = Self(color: { $0.color(\.accent) }, fallback: .accentColor)
}

extension View {
    /// System controls keep the platform's default unless this is a product-owned action.
    @ViewBuilder func themePrimaryButton(glass: Bool = false, highContrastTint: Bool = false) -> some View {
        modifier(ThemePrimaryButton(glass: glass, highContrastTint: highContrastTint))
    }

    func themeSecondaryButton() -> some View { buttonStyle(.bordered) }
    func themeRowButton() -> some View { buttonStyle(.borderless) }
    func themePlainButton() -> some View { buttonStyle(.plain) }
    func themeGlassButton() -> some View { buttonStyle(.glass) }

    func themeNoticeSymbol() -> some View { font(.system(size: 120)) }  // allow text-style: sizes a decorative symbol.
    func themeCodeFont() -> some View { font(.system(.body, design: .monospaced)) }

    func themeFont(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> some View {
        modifier(ThemeType(style: style, weight: weight))
    }
}

private struct ThemePrimaryButton: ViewModifier {
    let glass: Bool
    let highContrastTint: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        switch Product.themeButton {
        case .native:
            if glass, contrast != .increased, !reduceTransparency {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.borderedProminent).tint(highContrastTint && contrast == .increased ? .primary : nil)
            }
        case .filled, .outline:
            content.buttonStyle(ExpressionButton())
        }
    }
}

private struct ExpressionButton: ButtonStyle {
    @Environment(\.self) private var environment

    func makeBody(configuration: Configuration) -> some View {
        let palette = Theme.palette(in: environment)
        let filled = Product.themeButton == .filled && palette != nil
        let edge = palette?.color(\.text) ?? .primary
        let background = filled ? palette?.color(\.accent) ?? .clear : palette?.color(\.page) ?? .clear
        let foreground = filled ? palette?.accentLabel ?? edge : edge

        configuration.label
            .themeFont(.headline, weight: .semibold)
            .foregroundStyle(foreground)
            .padding(.horizontal, Theme.inset)
            .padding(.vertical, Theme.spacing / 2)
            .frame(minWidth: Theme.target, minHeight: Theme.target)
            .background(background, in: Theme.shape)
            .overlay { Theme.shape.strokeBorder(edge, lineWidth: filled ? 0 : 1) }
            .contentShape(Rectangle())
            .opacity(!environment.isEnabled || configuration.isPressed ? 0.65 : 1)
    }
}

private struct ThemeType: ViewModifier {
    let style: Font.TextStyle
    let weight: Font.Weight
    @ScaledMetric private var size: CGFloat

    init(style: Font.TextStyle, weight: Font.Weight?) {
        self.style = style
        self.weight = weight ?? (style == .headline ? .semibold : .regular)
        let base: CGFloat =
            switch style {
            case .largeTitle: 34
            case .title: 28
            case .title2: 22
            case .title3: 20
            case .headline, .body: 17
            case .callout: 16
            case .subheadline: 15
            case .footnote: 13
            case .caption: 12
            case .caption2: 11
            @unknown default: 17
            }
        _size = ScaledMetric(wrappedValue: base * Product.themeScale, relativeTo: style)
    }

    func body(content: Content) -> some View {
        if !Product.themeFace.isEmpty {
            content.font(.custom(Product.themeFace, fixedSize: size).weight(weight))  // allow text-style: ScaledMetric scales it.
        } else if Product.themeScale != 1 {
            content.font(.system(size: size, weight: weight, design: Typography.design))  // allow text-style: ScaledMetric scales it.
        } else {
            content.font(.system(style, design: Typography.design, weight: weight))
        }
    }
}
