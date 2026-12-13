import Foundation

/// Facts about this product. The workshop writes this file from `product.json`.
/// Change a fact there and run `make update`; an edit made here stops that update.
enum Product {
    static let name = "{{SWIFT_NAME}}"

    /// The pages the product's site publishes for this app. Empty until `links` in `product.json` names them.
    static let links: [ProductLink] = [
{{PRODUCT_LINKS}}
    ]

    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }
}

struct ProductLink: Identifiable {
    let title: String
    let symbol: String
    let address: String

    var id: String { address }
    var url: URL? { URL(string: address) }
}
