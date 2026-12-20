#if MODULE_COMMERCE_STOREKIT2
import Foundation
import Observation
import StoreKit
import os

/// StoreKit's `Product` and the app's own `Product` (`Shared/Product.swift`) share a name, so StoreKit's is written
/// out. SwiftUI has a `Transaction` too, so StoreKit's is written out as well.
typealias StoreProduct = StoreKit.Product

/// What went wrong with a purchase or a restore. `PurchasesView` says it in words and names the next step.
enum PurchaseProblem: Equatable, Sendable {
    /// The purchase did not finish.
    case purchase
    /// The restore did not finish.
    case restore
    /// The App Store sent a transaction whose signature did not check out. Nothing was granted.
    case unverified
    /// This device or account may not buy: parental controls, or a limit set by the person who manages the account.
    case notAllowed
}

/// What a person bought, what it gives them, and how the app keeps that when the App Store cannot be reached.
///
/// Three things are kept apart. The App Store decides what was bought. `Entitlement.access` turns the purchases into
/// access, and reads no store, so every rule is tested without one. This class asks, records, and hands the rules what
/// they need. A transaction is finished only after the purchase it holds is on disk, so one that could not be recorded
/// comes back from the App Store at the next launch.
///
/// `phase` is the person's buying action, and changes only through `PurchasePhase.next`; `docs/ux/STATES.md` draws the
/// chart. Access is not a phase. It is worked out each time from the purchases and the trust, so it cannot be left stale.
@Observable
final class Purchases {
    private(set) var phase = PurchasePhase.idle
    /// Why the phase is `failed`. Nil in every other phase.
    private(set) var problem: PurchaseProblem?
    /// What the person can use now.
    private(set) var access = Access.lapsed(.never)
    /// What the App Store last said the person bought. A transaction it signed since is added.
    private(set) var purchases: [Purchase] = []
    /// When the App Store last answered, and the latest moment seen on the clock.
    private(set) var trust: Trust?
    /// True while the app asks the App Store what the person bought.
    private(set) var isChecking = false
    /// True when the last check could not reach the App Store. What the person paid for goes on.
    private(set) var isOffline = false

    private let store: PurchaseStore
    private let clock: @Sendable () -> Date
    /// Off for this launch when a newer version of the app wrote the file or it cannot be read yet, and after Erase
    /// Everything. What the person holds stays in memory, and the next launch asks the App Store again.
    private var isWriting = true
    @ObservationIgnored private var listener: Task<Void, Never>?
    /// What arrived while the App Store was being asked. An answer that was put together before a purchase must not drop it.
    @ObservationIgnored private var arrivals: [Purchase] = []
    @ObservationIgnored private var asking = 0
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "purchases")

    init(store: PurchaseStore = .standard, clock: @escaping @Sendable () -> Date = { .now }) {
        self.store = store
        self.clock = clock
        switch store.load() {
        case .saved(let saved):
            purchases = saved.purchases
            trust = saved.trust
        case .newer, .locked:
            isWriting = false
        }
        advance()
    }

    /// The purchase a refund request names: the newest one the App Store has not refunded.
    var refundable: Purchase? {
        purchases.filter { $0.isVerified && $0.revoked == nil && $0.transactionID != 0 }.max { $0.stamp < $1.stamp }
    }

    /// Whether the person holds a subscription, so Manage Subscription has something to open.
    var hasSubscription: Bool {
        purchases.contains { $0.isVerified && $0.kind == .subscription }
    }

    // MARK: Launch and the clock

    /// Starts listening for transactions that happen outside the app, such as a renewal, a refund, an Ask to Buy approval,
    /// or a purchase made on another device. Call it once at launch. A second call does nothing.
    func start() {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            // Transactions the app has not finished come first, so none waits for an update to arrive.
            for await result in StoreKit.Transaction.unfinished { await self?.receive(result) }
            await self?.refresh()
            for await result in StoreKit.Transaction.updates { await self?.receive(result) }
        }
    }

    /// Moves the latest moment seen forward, and works access out again. Call it when the app opens or comes back, because
    /// a paid period ends as time passes and a clock set back must gain nothing.
    func advance() {
        if let trust {
            let moved = trust.advancing(to: clock())
            if moved != trust {
                self.trust = moved
                persist()
            }
        }
        settle()
    }

    private func settle() {
        access = Entitlement.access(for: purchases, trust: trust, now: clock())
    }

    // MARK: Asking the App Store

    /// Asks the App Store what the person bought. True when it answered. When it cannot be reached the purchases and the
    /// trust stay as they were, and so does what the person paid for.
    @discardableResult
    func refresh() async -> Bool {
        guard !isChecking else { return false }
        isChecking = true
        defer { isChecking = false }
        return await check()
    }

    private func check() async -> Bool {
        advance()
        asking += 1
        defer {
            asking -= 1
            if asking == 0 { arrivals = [] }
        }
        do {
            let found = try await Self.ask()
            answered(found + arrivals, at: clock())
            return true
        } catch {
            unreachable(error)
            return false
        }
    }

    /// What the App Store says the person bought. The request for the products is the one that proves the App Store
    /// answered, because it throws when the store cannot be reached. Whether StoreKit may answer it from a cache is not
    /// confirmed. A person gains nothing from it but the offline window after a subscription's paid period.
    private static func ask() async throws -> [Purchase] {
        let products = try await StoreProduct.products(for: ProductCatalog.all)
        var found: [Purchase] = []
        var groups: Set<String> = []
        for product in products {
            if let latest = await StoreKit.Transaction.latest(for: product.id) { found.append(Purchase(latest)) }
            if let subscription = product.subscription, groups.insert(subscription.subscriptionGroupID).inserted {
                for status in try await subscription.status { found.append(Purchase(status)) }
            }
        }
        // Purchases of a product the catalog no longer lists still count.
        for await result in StoreKit.Transaction.currentEntitlements { found.append(Purchase(result)) }
        return found
    }

    /// Takes the App Store's answer as the whole truth: the purchases it named replace the ones kept, and the answer's
    /// moment becomes the trust. A purchase it did not name is gone, which is how a refund that arrived while the app was
    /// closed takes effect.
    func answered(_ found: [Purchase], at now: Date) {
        var byTransaction: [String: Purchase] = [:]
        for purchase in found {
            let key = "\(purchase.productID) \(purchase.transactionID)"
            // The subscription's status says more than the transaction alone, so it wins, unless the transaction is a refund.
            if let kept = byTransaction[key], kept.renewal != nil, purchase.renewal == nil, purchase.revoked == nil { continue }
            byTransaction[key] = purchase
        }
        purchases = byTransaction.values.sorted { ($0.stamp, $0.productID) < ($1.stamp, $1.productID) }
        trust = .answered(at: now, signed: purchases.compactMap(\.signedDate).max())
        isOffline = false
        settle()
        persist()
    }

    /// The App Store could not be reached. Nothing the app knows changes, and the window keeps running.
    func unreachable(_ error: (any Error)?) {
        if let error { log.error("Check purchases failed. \(error.localizedDescription, privacy: .private)") }
        isOffline = true
        settle()
    }

    // MARK: Transactions

    /// A transaction that arrived outside a purchase the person just made.
    private func receive(_ result: VerificationResult<StoreKit.Transaction>) async {
        let isApproval = phase == .waiting
        guard await accept(result) else { return }
        if isApproval, case .verified(let transaction) = result, transaction.revocationDate == nil {
            send(.approved)
        }
    }

    /// Records the purchase in a transaction, and finishes the transaction once it is recorded. False when it was not
    /// recorded as access: the signature did not check out, or the record could not be kept. The App Store sends it again.
    @discardableResult
    private func accept(_ result: VerificationResult<StoreKit.Transaction>) async -> Bool {
        let kept = record(Purchase(result))
        guard kept, case .verified(let transaction) = result else { return false }
        await transaction.finish()
        return true
    }

    /// Adds one purchase, works access out again, and writes it down. True when it is verified and on disk.
    ///
    /// An unverified purchase is shown for what it is and is never written, so it cannot become access after a restart.
    @discardableResult
    func record(_ purchase: Purchase) -> Bool {
        merge(purchase)
        if asking > 0 { arrivals.append(purchase) }
        // A first purchase has no earlier answer to trust. The transaction is the App Store's, signed just now.
        if trust == nil, purchase.isVerified {
            trust = .answered(at: clock(), signed: purchase.signedDate)
        }
        settle()
        return purchase.isVerified && persist()
    }

    private func merge(_ purchase: Purchase) {
        if purchase.isVerified {
            // A later record of the same product from the same owner wins, so a late delivery cannot bring back what a
            // newer one changed.
            let isOutdated = purchases.contains {
                $0.isVerified && $0.productID == purchase.productID && $0.ownership == purchase.ownership && $0.stamp > purchase.stamp
            }
            if isOutdated { return }
            purchases.removeAll {
                $0.isVerified && $0.productID == purchase.productID && $0.ownership == purchase.ownership
            }
        } else {
            purchases.removeAll { !$0.isVerified && $0.transactionID == purchase.transactionID }
        }
        purchases.append(purchase)
    }

    @discardableResult
    private func persist() -> Bool {
        guard isWriting else { return false }
        return store.save(PurchaseStore.Saved(trust: trust, purchases: purchases.filter(\.isVerified)))
    }

    // MARK: What the person does

    /// The person started a purchase, from a StoreKit view.
    func began() {
        problem = nil
        send(.buy)
    }

    /// A StoreKit view finished a purchase, or failed to.
    func completed(_ result: Result<StoreProduct.PurchaseResult, any Error>) async {
        // A purchase the view began without telling the app still shows its result.
        if phase != .buying { began() }
        switch result {
        case .success(.success(let verification)):
            await accept(verification)
            if case .verified = verification { send(.bought) } else { fail(.unverified) }
        case .success(.userCancelled):
            send(.cancelled)
        case .success(.pending):
            send(.held)
        case .failure(StoreKitError.userCancelled):
            send(.cancelled)
        case .failure(StoreProduct.PurchaseError.purchaseNotAllowed):
            fail(.notAllowed)
        case .failure(let error):
            log.error("Purchase failed. \(error.localizedDescription, privacy: .private)")
            fail(.purchase)
        case .success:
            fail(.purchase)
        }
    }

    /// Restore Purchases: asks the App Store to send what this Apple Account bought, then checks again. Signing in is the
    /// only time the App Store shows a prompt, so this runs only when the person chooses it.
    /// Says how it ended, for the button that asked.
    @discardableResult
    func restore() async -> ActionEnd {
        guard send(.restore) else { return .cancelled }
        problem = nil
        do {
            try await AppStore.sync()
            if await check() {
                send(.restored)
                return .done
            }
            fail(.restore)
        } catch StoreKitError.userCancelled {
            // The person said no to signing in. Nothing is said, and what they had is still theirs.
            send(.restored)
            return .cancelled
        } catch {
            log.error("Restore failed. \(error.localizedDescription, privacy: .private)")
            fail(.restore)
        }
        return .failed(
            String(localized: "The purchases could not be restored. Your work is safe. Check your connection and try again."))
    }

    /// The person closed the note about a purchase that is waiting or did not finish.
    func dismiss() {
        send(.dismissed)
        problem = nil
    }

    /// For Erase Everything. The file goes with the other stores, and what the person holds stays in memory for this
    /// launch. Nothing is written again until the next launch, which asks the App Store and finds the purchases.
    func stopWriting() {
        isWriting = false
    }

    private func fail(_ problem: PurchaseProblem) {
        if send(.failed) { self.problem = problem }
    }

    @discardableResult
    private func send(_ event: PurchaseEvent) -> Bool {
        guard let next = phase.next(event) else { return false }
        phase = next
        return true
    }
}

nonisolated extension Purchase {
    /// The date that tells which of two records of one product is later.
    var stamp: Date { signedDate ?? purchased }

    /// A transaction as the App Store signed it. `isVerified` is false when the signature did not check out.
    init(_ result: VerificationResult<StoreKit.Transaction>) {
        let transaction = result.unsafePayloadValue
        let isVerified: Bool
        switch result {
        case .verified: isVerified = true
        case .unverified: isVerified = false
        }
        self.init(
            productID: transaction.productID,
            kind: transaction.productType == .autoRenewable ? .subscription : .oneTime,
            purchased: transaction.purchaseDate,
            expires: transaction.expirationDate,
            revoked: transaction.revocationDate,
            isUpgraded: transaction.isUpgraded,
            ownership: transaction.ownershipType == .familyShared ? .familyShared : .purchased,
            isVerified: isVerified,
            transactionID: transaction.id,
            signedDate: transaction.signedDate,
            signed: result.jwsRepresentation)
    }

    /// A subscription's latest transaction with its state: subscribed, in the billing grace period, retrying a payment,
    /// expired, or revoked.
    init(_ status: StoreProduct.SubscriptionInfo.Status) {
        self.init(status.transaction)
        renewal =
            switch status.state {
            case .subscribed: .subscribed
            case .inGracePeriod: .inGracePeriod
            case .inBillingRetryPeriod: .inBillingRetryPeriod
            case .revoked: .revoked
            // A state this app does not know gives nothing.
            default: .expired
            }
        // Without a verified renewal record the grace period has no known end, and the rules give nothing.
        if case .verified(let info) = status.renewalInfo { graceEnds = info.gracePeriodExpirationDate }
    }
}
#endif
