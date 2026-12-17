import SwiftUI

/// Two text colors that the system's own choice leaves too faint with Increase Contrast on, measured by `make readings`
/// on 2026-12-15 with iOS 27.2. WCAG 2.2, success criterion 1.4.3, asks for 4.5 to 1.
extension View {
    /// For the label of a prominent button. The system draws it in white on the accent color, and in dark with Increase
    /// Contrast on its blue is so light that white reads 2.1 to 1. This draws it in black where white reads too little.
    func readableOnAccent() -> some View {
        modifier(ReadableOnAccent())
    }
}

private struct ReadableOnAccent: ViewModifier {
    @Environment(\.self) private var environment

    func body(content: Content) -> some View {
        // A button that cannot be used now keeps the fainter label the system gives it.
        if Product.themeButton == .native, environment.isEnabled, whiteIsTooFaint {
            content.foregroundStyle(.black)  // allow adaptive-color: it is chosen for the accent in this appearance.
        } else {
            content
        }
    }

    /// Apple allows 3 to 1 for a button's bold label when Increase Contrast raises it, so that is the floor without it.
    private var whiteIsTooFaint: Bool {
        let fill = Color.accentColor.resolve(in: environment)
        let luminance = 0.2126 * Double(fill.linearRed) + 0.7152 * Double(fill.linearGreen) + 0.0722 * Double(fill.linearBlue)
        let white = 1.05 / (luminance + 0.05)
        return white < (environment.colorSchemeContrast == .increased ? 4.5 : 3) && white < (luminance + 0.05) / 0.05
    }
}

/// The red of a row that deletes something. On the lighter ground of a sheet in dark, the system's red reads 4.1 to 1
/// with Increase Contrast on, so there it moves toward the text color: lighter in dark, and darker in light.
struct DestructiveText: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        guard environment.isEnabled else { return .secondary }
        return environment.colorSchemeContrast == .increased ? Color.red.mix(with: .primary, by: 0.15) : .red
    }
}

extension ShapeStyle where Self == DestructiveText {
    static var destructiveText: DestructiveText { DestructiveText() }
}
