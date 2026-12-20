#if MODULE_COMMERCE_STOREKIT2
import Foundation

/// One purchase as the rules read it: plain values taken from a transaction the App Store signed, so every rule can be
/// tested with no store. `Purchases` fills it in from StoreKit's `Transaction` and, for a subscription, its renewal state.
nonisolated struct Purchase: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// A product that is bought once and kept.
        case oneTime
        /// A product that is billed again and again until the person stops it.
        case subscription
    }

    enum Ownership: String, Codable, Sendable {
        case purchased
        /// Bought by someone in the person's Family Sharing group.
        case familyShared
    }

    /// A subscription's state, as the App Store reports it.
    enum Renewal: String, Codable, Sendable {
        case subscribed, inGracePeriod, inBillingRetryPeriod, expired, revoked
    }

    var productID: String
    var kind: Kind
    var purchased: Date
    /// When a subscription's paid period ends.
    var expires: Date?
    /// When the App Store refunded or revoked it. A purchase with a date here gives nothing.
    var revoked: Date?
    /// A higher level of the same subscription replaced this one, and that one carries the access.
    var isUpgraded = false
    var ownership = Ownership.purchased
    var renewal: Renewal?
    /// When the billing grace period ends, for a subscription in it.
    var graceEnds: Date?
    /// False when the App Store's signature on the transaction did not check out.
    var isVerified = true
    /// The transaction's number, which the refund request names.
    var transactionID: UInt64 = 0
    /// The date the App Store signed the transaction. A device's clock cannot be set before it.
    var signedDate: Date?
    /// The signed transaction as the App Store sent it. It is the evidence behind the other fields, and the same text a
    /// server of yours can check with Apple's public keys.
    var signed: String?
}

/// When the App Store last answered, and the latest moment the app has seen on the device's clock.
///
/// `seen` is why setting the clock back gains nothing: every check moves it forward, and the rules read the later of it
/// and the clock. Only an answer from the App Store can lower it, because that answer carries a date the App Store signed.
nonisolated struct Trust: Codable, Equatable, Sendable {
    /// The moment of the last answer from the App Store.
    var verified: Date
    /// The latest moment recorded, never earlier than `verified`.
    var seen: Date

    /// The same trust after the app read the clock at `now`. `seen` moves forward and never back.
    func advancing(to now: Date) -> Trust {
        Trust(verified: verified, seen: max(seen, now))
    }

    /// The trust after the App Store answered at `now`. `signed` is the latest date on a transaction in the answer. The App
    /// Store signed it, so a clock that is behind cannot put the moment before it.
    static func answered(at now: Date, signed: Date? = nil) -> Trust {
        let moment = max(now, signed ?? now)
        return Trust(verified: moment, seen: moment)
    }
}

/// Why a person has no access. Each one has words and a next step in `PurchasesView`.
nonisolated enum Lapse: Equatable, Sendable {
    /// Nothing was ever bought on this account, as far as the app knows.
    case never
    /// A subscription ended.
    case expired
    /// A renewal payment failed, and the grace period, if there was one, is over.
    case billingRetry
    /// The App Store refunded or revoked it.
    case refunded
    /// The App Store's signature did not check out.
    case unverified
    /// A subscription's paid period ended while the App Store could not be asked whether it renewed, and the offline window
    /// after it is over.
    case notChecked
}

/// What a person can use right now.
nonisolated enum Access: Equatable, Sendable {
    /// A product bought once.
    case owned
    case subscribed(until: Date)
    /// A renewal payment failed, and the App Store is still trying. Access continues until the grace period ends.
    case inGrace(until: Date)
    /// The paid period ended and the App Store could not be asked whether it renewed. Access continues for the offline window.
    case unconfirmed(until: Date)
    case lapsed(Lapse)

    var grantsAccess: Bool {
        if case .lapsed = self { return false }
        return true
    }
}

/// The rules that turn purchases into access. They read no store, no clock, and no file, so a test gives each one the
/// purchases, the trust, and the moment, and reads the answer.
///
/// The policy is the factory's own, not Apple's. `modules/commerce/README.md` states it, with Apple's pages.
nonisolated enum Entitlement {
    /// How long a subscription goes on after its paid period when the App Store cannot be asked whether it renewed. What a
    /// person paid for needs no connection: a product bought once has no end, and a subscription lasts the period it was paid
    /// for, however long the device is offline. A refund made in that time takes effect at the next answer.
    static let offlineWindow: TimeInterval = 3 * 24 * 60 * 60

    /// What one purchase gives: access, a reason for none, or nothing to say because another purchase replaced it.
    private enum Verdict {
        case gives(Access)
        case denies(Lapse)
        case replaced
    }

    static func access(
        for purchases: [Purchase], trust: Trust?, now: Date, window: TimeInterval = offlineWindow
    ) -> Access {
        // No answer from the App Store has ever been kept, so nothing here can be trusted.
        guard let trust else {
            return .lapsed(purchases.contains { !$0.isVerified } ? .unverified : .never)
        }
        // A clock set back is never earlier than a moment already seen.
        let clock = max(now, trust.seen, trust.verified)
        let verdicts = purchases.map { verdict(for: $0, at: clock, trust: trust, window: window) }
        let gives = verdicts.compactMap { verdict -> Access? in
            if case .gives(let access) = verdict { access } else { nil }
        }
        if let best = gives.max(by: { precedence($0) < precedence($1) }) {
            return best
        }
        let denies = verdicts.compactMap { verdict -> Lapse? in
            if case .denies(let lapse) = verdict { lapse } else { nil }
        }
        return .lapsed(denies.max(by: { precedence($0) < precedence($1) }) ?? .never)
    }

    private static func verdict(for purchase: Purchase, at clock: Date, trust: Trust, window: TimeInterval) -> Verdict {
        guard purchase.isVerified else { return .denies(.unverified) }
        if purchase.revoked != nil { return .denies(.refunded) }
        if purchase.isUpgraded { return .replaced }
        switch purchase.kind {
        case .oneTime:
            return .gives(.owned)
        case .subscription:
            switch purchase.renewal {
            case .revoked: return .denies(.refunded)
            case .expired: return .denies(.expired)
            case .inBillingRetryPeriod: return .denies(.billingRetry)
            case .inGracePeriod:
                guard let end = purchase.graceEnds, end > clock else { return .denies(.billingRetry) }
                return .gives(.inGrace(until: end))
            case .subscribed, nil:
                guard let end = purchase.expires else { return .denies(.expired) }
                if end > clock { return .gives(.subscribed(until: end)) }
                // The App Store answered after the period ended and named no later one, so it did not renew.
                guard trust.verified < end else { return .denies(.expired) }
                let held = end.addingTimeInterval(window)
                return held > clock ? .gives(.unconfirmed(until: held)) : .denies(.notChecked)
            }
        }
    }

    /// Which access wins when a person has several: a purchase kept for good, then the subscription that lasts longest.
    private static func precedence(_ access: Access) -> (tier: Int, ends: TimeInterval) {
        switch access {
        case .owned: (4, 0)
        case .subscribed(let end): (3, end.timeIntervalSinceReferenceDate)
        case .inGrace(let end): (2, end.timeIntervalSinceReferenceDate)
        case .unconfirmed(let end): (1, end.timeIntervalSinceReferenceDate)
        case .lapsed: (0, 0)
        }
    }

    /// Which reason to show when there are several: the one the person can do least about comes first.
    private static func precedence(_ lapse: Lapse) -> Int {
        switch lapse {
        case .refunded: 5
        case .billingRetry: 4
        case .expired: 3
        case .unverified: 2
        case .notChecked: 1
        case .never: 0
        }
    }
}
#endif
