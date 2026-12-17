#if MODULE_COMMERCE_STOREKIT2
import StoreKit
import SwiftUI

/// The purchases section of Settings: what the person has, and the ways to change it.
///
/// Apple's own StoreKit views sell the products, so the prices, the subscription terms, and the confirmation sheet are the
/// system's. This section says what the person has and why, and keeps Restore Purchases, Manage Subscription, and a
/// refund request one step away.
struct PurchasesSection: View {
    @Environment(Purchases.self) private var purchases: Purchases?
    @Environment(\.openURL) private var openURL
    @State private var isChoosing = false
    @State private var isManaging = false
    @State private var isRefunding = false

    /// Where a person manages subscriptions on a Mac that has no system sheet for it. Apple's StoreKit pages name this
    /// address, read 2026-12-15.
    private static let subscriptionsPage = URL(string: "https://apps.apple.com/account/subscriptions")!

    var body: some View {
        if let purchases {
            Section("Purchases") {
                // On this one row, because SwiftUI gives a section's modifiers to each of its rows.
                AccessLine(access: purchases.access)
                    .onChange(of: purchases.access.grantsAccess) { _, gives in
                        if gives { AccessibilityNotification.Announcement(String(localized: "Your purchase is ready.")).post() }
                    }
                if purchases.isChecking, !purchases.access.grantsAccess {
                    ProgressView("Checking Purchases")
                }
                PurchaseNote(purchases: purchases, choose: { isChoosing = true })
                if AppStore.canMakePayments {
                    Button("See Purchase Options") { isChoosing = true }
                        .sheet(isPresented: $isChoosing) {
                            PurchaseOptions().environment(purchases)
                        }
                } else {
                    Text("Purchases are turned off on this device.")
                        .foregroundStyle(.secondary)
                }
                ActionButton("Restore Purchases", ended: "Restored") {
                    await purchases.restore()
                    return purchases.problem == nil
                        ? .done
                        : .failed(
                            String(localized: "The purchases could not be restored. Your work is safe. Check your connection and try again."))
                }
                    .disabled(purchases.phase == .restoring)
                if purchases.hasSubscription {
                    Button("Manage Subscription") { manage() }
                        .modifier(ManageSubscriptionSheet(isPresented: $isManaging))
                }
                if let refundable = purchases.refundable {
                    Button("Request a Refund") { isRefunding = true }
                        .refundRequestSheet(for: refundable.transactionID, isPresented: $isRefunding)
                }
                PolicyLinksList()
            }
        }
    }

    private func manage() {
        #if os(macOS)
        // The system sheet for this is new in macOS 27.3. Before it, the person manages subscriptions on the web.
        if #unavailable(macOS 27.3) {
            openURL(Self.subscriptionsPage)
            return
        }
        #endif
        isManaging = true
    }
}

/// What the person has, in a sentence.
struct AccessLine: View {
    let access: Access

    var body: some View {
        switch access {
        case .owned:
            Label("Purchased", systemImage: "checkmark.circle")
        case .subscribed(let end):
            Label("Subscribed until \(end, format: .dateTime.day().month().year())", systemImage: "checkmark.circle")
        case .inGrace(let end):
            Label(
                "Your payment did not go through. You keep access until \(end, format: .dateTime.day().month().year()). Update your payment method in your Apple Account.",
                systemImage: "exclamationmark.circle")
        case .unconfirmed(let end):
            Label(
                "Your subscription was due to renew while you were offline. You keep access until \(end, format: .dateTime.day().month().year()). Connect to the internet and the app checks it.",
                systemImage: "wifi.exclamationmark")
        case .lapsed(let lapse):
            switch lapse {
            case .never:
                Text("Nothing purchased yet.")
            case .expired:
                Text("Your subscription ended.")
            case .billingRetry:
                Text("Your payment did not go through. Update your payment method in your Apple Account.")
            case .refunded:
                Text("This purchase was refunded.")
            case .unverified:
                Text("The App Store could not confirm this purchase. Choose Restore Purchases to ask again.")
            case .notChecked:
                Text("Connect to the internet so the App Store can check your subscription.")
            }
        }
    }
}

/// What to say about a purchase that is waiting or did not finish, with the next step. Nothing for one the person canceled.
struct PurchaseNote: View {
    let purchases: Purchases
    let choose: () -> Void

    var body: some View {
        switch purchases.phase {
        case .idle, .buying:
            EmptyView()
        case .restoring:
            ProgressView("Restoring Purchases")
        case .waiting:
            VStack(alignment: .leading, spacing: 8) {
                Text("Waiting for approval. Your purchase finishes when the person who manages your account approves it.")
                Button("OK") { purchases.dismiss() }
                    .buttonStyle(.borderless)
            }
        case .failed:
            VStack(alignment: .leading, spacing: 8) {
                failure
                HStack {
                    if let retry {
                        Button("Try Again") {
                            purchases.dismiss()
                            retry()
                        }
                    }
                    Button("OK") { purchases.dismiss() }
                }
                .buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder
    private var failure: some View {
        switch purchases.problem {
        case .purchase?: Text("The purchase did not finish. Your work is safe.")
        case .restore?: Text("The purchases could not be restored. Your work is safe. Check your connection and try again.")
        case .unverified?:
            Text("The App Store could not confirm this purchase, so the app gave nothing for it. Choose Restore Purchases to ask again.")
        case .notAllowed?: Text("Purchases are not allowed on this device or account. The person who manages the account can change that.")
        case nil: EmptyView()
        }
    }

    private var retry: (() -> Void)? {
        switch purchases.problem {
        case .purchase?: choose
        case .restore?: { Task { await purchases.restore() } }
        case .unverified?, .notAllowed?, nil: nil
        }
    }
}

/// The sheet that sells the products, with Apple's own StoreKit views.
struct PurchaseOptions: View {
    @Environment(Purchases.self) private var purchases: Purchases?
    @Environment(\.dismiss) private var dismiss
    @State private var kind = Kind.subscription

    private enum Kind { case oneTime, subscription }

    private var kinds: [Kind] {
        (ProductCatalog.oneTime.isEmpty ? [] : [.oneTime]) + (ProductCatalog.subscriptions.isEmpty ? [] : [.subscription])
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let purchases { AccessLine(access: purchases.access).padding() }
                if kinds.count > 1 {
                    Picker("Purchase type", selection: $kind) {
                        Text("Buy Once").tag(Kind.oneTime)
                        Text("Subscribe").tag(Kind.subscription)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                }
                shelf
                    .onInAppPurchaseStart { _ in purchases?.began() }
                    .onInAppPurchaseCompletion { _, result in await purchases?.completed(result) }
            }
            .navigationTitle("Purchases")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
        .onAppear {
            if let first = kinds.first, !kinds.contains(kind) { kind = first }
        }
    }

    @ViewBuilder
    private var shelf: some View {
        switch kinds.count > 1 ? kind : (kinds.first ?? kind) {
        case .oneTime:
            StoreView(ids: ProductCatalog.oneTime)
        case .subscription:
            SubscriptionStoreView(productIDs: ProductCatalog.subscriptions)
                .modifier(PolicyDestinations())
        }
    }
}

/// Where the product's terms and privacy pages are, from `product.json`.
enum PolicyLinks {
    /// The symbols the generator gives these two pages in `Product.links`. `LINKS` in `tooling/generate/starter.py` names
    /// them, and a test holds the two lists equal.
    static let termsSymbol = "doc.text"
    static let privacySymbol = "hand.raised"

    static var terms: URL? { Product.links.first { $0.symbol == termsSymbol }?.url }
    static var privacy: URL? { Product.links.first { $0.symbol == privacySymbol }?.url }

}

/// The terms and privacy links the product has, so a person can read them before they pay. A product with neither shows nothing.
struct PolicyLinksList: View {
    var body: some View {
        ForEach(Product.links.filter { [PolicyLinks.termsSymbol, PolicyLinks.privacySymbol].contains($0.symbol) }) { link in
            if let url = link.url {
                Link(destination: url) {
                    Label {
                        Text(link.title)
                    } icon: {
                        Image(systemName: link.symbol)
                    }
                }
            }
        }
    }
}

/// Points the subscription view's Terms of Service and Privacy Policy buttons at the product's own pages, when it has them.
private struct PolicyDestinations: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        switch (PolicyLinks.terms, PolicyLinks.privacy) {
        case (let terms?, let privacy?):
            content
                .subscriptionStorePolicyDestination(url: terms, for: .termsOfService)
                .subscriptionStorePolicyDestination(url: privacy, for: .privacyPolicy)
        case (let terms?, nil):
            content.subscriptionStorePolicyDestination(url: terms, for: .termsOfService)
        case (nil, let privacy?):
            content.subscriptionStorePolicyDestination(url: privacy, for: .privacyPolicy)
        case (nil, nil):
            content
        }
    }
}

/// Manage Subscription as the system's own sheet. On a Mac before macOS 27.3 there is no such sheet.
private struct ManageSubscriptionSheet: ViewModifier {
    @Binding var isPresented: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(macOS)
        if #available(macOS 27.3, *) {
            content.manageSubscriptionsSheet(isPresented: $isPresented)
        } else {
            content
        }
        #else
        content.manageSubscriptionsSheet(isPresented: $isPresented)
        #endif
    }
}
#endif
