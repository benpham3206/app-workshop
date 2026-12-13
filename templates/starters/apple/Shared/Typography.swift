import SwiftUI

/// The app's one type decision: which system design every text style draws in.
///
/// SF Pro, SF Pro Rounded, New York, and SF Mono ship with the system. Apple's license forbids
/// bundling them, so the app names a design and the system supplies the font at every size,
/// weight, and Dynamic Type setting. The identity in `product.json` chose this one. To use a
/// licensed font of your own instead, add the file and its license, and see `docs/design/TYPE.md`.
enum Typography {
    static let design: Font.Design = .{{FONT_DESIGN}}
}
