import SwiftUI

/// The app's one type decision: which system design, and which width, every text style draws in.
///
/// SF Pro, SF Pro Rounded, New York, and SF Mono ship with the system. Apple's license forbids
/// bundling them, so the app names a design and the system supplies the font at every size,
/// weight, and Dynamic Type setting. The design direction in `product.json` chose these, or the
/// identity did if no direction is chosen. To use a licensed font of your own instead, add the
/// file and its license, and see `docs/design/TYPE.md`.
enum Typography {
    static let design: Font.Design = .{{FONT_DESIGN}}
    /// Only the default design has widths. `nil` keeps the platform's own.
    static let width: Font.Width? = {{FONT_WIDTH}}
}

extension View {
    /// The app's type, set once on a root view so every text style below it follows.
    ///
    /// A navigation title is drawn by the system bar, which does not read this, so it stays in
    /// the default design.
    @ViewBuilder
    func appTypography(design: Font.Design = Typography.design, width: Font.Width? = Typography.width) -> some View {
        if Product.themeFace.isEmpty {
            fontDesign(design).fontWidth(width)
        } else {
            font(.custom(Product.themeFace, size: 17 * Product.themeScale, relativeTo: .body))
        }
    }
}
