// The workshop writes this file from product.json, so the formatter leaves it alone.
// swift-format-ignore-file

import SwiftUI

/// Facts about this product. The workshop writes this file from `product.json`.
/// Change a fact there and run `make update`; an edit made here stops that update.
enum Product {
    static let name = "{{SWIFT_NAME}}"

    /// The app group the app and its widgets share a folder through. The workshop writes the same id into their
    /// entitlements, so a change here needs `make update`.
    nonisolated static let appGroup = "group.{{BUNDLE_ID}}"

    /// The pages the product's site publishes for this app. Empty until `links` in `product.json` names them.
    static let links: [ProductLink] = {{PRODUCT_LINKS}}

    /// The button that opens the settings on iPhone and iPad, from the identity in `product.json`.
    static let settingsEntry = SettingsEntry.{{SETTINGS_ENTRY}}
    static let themeSpacing: CGFloat = {{THEME_SPACING}}
    static let themeGapFactor: CGFloat = {{THEME_GAP_FACTOR}}
    static let themeRadius: CGFloat = {{THEME_RADIUS}}
    static let themeScale: CGFloat = {{THEME_SCALE}}
    static let themeFace = "{{THEME_FACE}}"
    static let themeButton: Theme.ButtonAppearance = .{{THEME_BUTTON}}
    static let themeMotion: Theme.Motion = .{{THEME_MOTION}}
    static let themeLayout: Theme.Layout = .{{THEME_LAYOUT}}
    static let acknowledgements: [(name: String, license: String)] = {{ACKNOWLEDGEMENTS}}
    static let themeLoading: Theme.Loading = .{{THEME_LOADING}}
    static let themeRows: Theme.Rows = .{{THEME_ROWS}}
    static let themeHaptics: Theme.Haptics = .{{THEME_HAPTICS}}
    nonisolated static let themeColors: [Theme.Palette]? = {{THEME_COLORS}}
    /// Whether the Mac app's window lets the desktop show through, from `translucent_window` in `product.json`.
    nonisolated static let translucentWindow = {{TRANSLUCENT_WINDOW}}

    /// The layers behind the empty list and the first run, from `material` in `product.json` or from the identity.
    /// Empty leaves those screens plain, and a finish leaves the first run plain.
    static let material: [MaterialLayer] = {{MATERIAL}}

    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }
}

/// How the settings button looks and what its sheet is called. A technical app shows a gear and
/// says Settings. An app led by its look shows three lines and says Menu. Both open the same
/// sheet, and both keep their own place in the toolbar.
enum SettingsEntry {
    case gear, lines

    var title: LocalizedStringResource {
        switch self {
        case .gear: "Settings"
        case .lines: "Menu"
        }
    }

    var symbol: String {
        switch self {
        case .gear: "gearshape"
        case .lines: "line.3.horizontal"
        }
    }
}

struct ProductLink: Identifiable {
    let title: LocalizedStringResource
    let symbol: String
    let address: String

    var id: String { address }
    var url: URL? { URL(string: address) }
}
