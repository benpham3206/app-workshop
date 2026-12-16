#if MODULE_COMMERCE_STOREKIT2
/// What the app sells, in one list. Replace both lists with your own product ids from App Store Connect, and make the same
/// change in `AppTests/Products.storekit`, the file Xcode and the tests use in place of the App Store.
///
/// `make release-check` fails while this file lists an id that starts with `sample.`.
enum ProductCatalog {
    /// Bought once and kept: a non-consumable product.
    static let oneTime = ["sample.plus"]

    /// Billed again and again until the person stops it: auto-renewable products, all in one subscription group.
    static let subscriptions = ["sample.pro.monthly"]

    static var all: [String] { oneTime + subscriptions }
}
#endif
