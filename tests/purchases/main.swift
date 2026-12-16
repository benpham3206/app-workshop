import Foundation

// The runner for the purchase rules in `App/Entitlement.swift`. It reads no store and no clock: every case gives the rules
// purchases, a trust, and a moment, and says what access follows. `tests/generation/test_purchases.py` compiles and runs it, and
// plants each fault of `tests/generation/mutants-swift.json` whose id starts with `purchases-` in the rules to see a case fail.
//
//   purchases-runner

let start = Date(timeIntervalSince1970: 1_800_000_000)
let day: TimeInterval = 24 * 60 * 60

func at(_ days: Double) -> Date { start.addingTimeInterval(days * day) }

func subscription(
    renewal: Purchase.Renewal? = .subscribed, expires: Double = 30, graceEnds: Double? = nil,
    verified: Bool = true, revoked: Bool = false, upgraded: Bool = false, ownership: Purchase.Ownership = .purchased,
    id: String = "sub"
) -> Purchase {
    Purchase(
        productID: id, kind: .subscription, purchased: at(0), expires: at(expires), revoked: revoked ? at(1) : nil,
        isUpgraded: upgraded, ownership: ownership, renewal: renewal, graceEnds: graceEnds.map(at), isVerified: verified)
}

func oneTime(verified: Bool = true, revoked: Bool = false, ownership: Purchase.Ownership = .purchased) -> Purchase {
    Purchase(
        productID: "once", kind: .oneTime, purchased: at(0), revoked: revoked ? at(1) : nil, ownership: ownership,
        isVerified: verified)
}

/// The App Store answered at the start, so the trust is fresh at day 0.
let fresh = Trust.answered(at: at(0))

func access(_ purchases: [Purchase], trust: Trust? = fresh, now: Double = 0) -> Access {
    Entitlement.access(for: purchases, trust: trust, now: at(now))
}

struct Check {
    let name: String
    let expect: () -> String?
}

func same(_ found: Access, _ wanted: Access) -> String? {
    found == wanted ? nil : "\(found), not \(wanted)"
}

let checks: [Check] = [
    Check(name: "a product bought once gives access with no end") { same(access([oneTime()]), .owned) },
    Check(name: "an active subscription gives access until it ends") { same(access([subscription()]), .subscribed(until: at(30))) },
    Check(name: "a subscription is over at the moment it ends") { same(access([subscription(expires: 5)], now: 5), .lapsed(.expired)) },
    Check(name: "an expired subscription gives none") {
        same(access([subscription(renewal: .expired, expires: -1)]), .lapsed(.expired))
    },
    Check(name: "a subscription the store calls expired gives none even with a date ahead") {
        same(access([subscription(renewal: .expired)]), .lapsed(.expired))
    },
    Check(name: "a subscription in its grace period gives access until the grace period ends") {
        same(access([subscription(renewal: .inGracePeriod, expires: -1, graceEnds: 6)]), .inGrace(until: at(6)))
    },
    Check(name: "a subscription whose grace period is over gives none") {
        same(access([subscription(renewal: .inGracePeriod, expires: -9, graceEnds: -1)]), .lapsed(.billingRetry))
    },
    Check(name: "a subscription in grace with no end date gives none") {
        same(access([subscription(renewal: .inGracePeriod, expires: -1)]), .lapsed(.billingRetry))
    },
    Check(name: "a subscription in billing retry gives none") {
        same(access([subscription(renewal: .inBillingRetryPeriod, expires: -1, graceEnds: 6)]), .lapsed(.billingRetry))
    },
    Check(name: "a refunded purchase gives none") { same(access([oneTime(revoked: true)]), .lapsed(.refunded)) },
    Check(name: "a refunded subscription gives none while its date is still ahead") {
        same(access([subscription(revoked: true)]), .lapsed(.refunded))
    },
    Check(name: "a subscription the store calls revoked gives none") {
        same(access([subscription(renewal: .revoked)]), .lapsed(.refunded))
    },
    Check(name: "an unverified purchase gives none") { same(access([oneTime(verified: false)]), .lapsed(.unverified)) },
    Check(name: "an unverified subscription gives none") { same(access([subscription(verified: false)]), .lapsed(.unverified)) },
    Check(name: "an unverified purchase does not hide a verified one") {
        same(access([oneTime(verified: false), subscription()]), .subscribed(until: at(30)))
    },
    Check(name: "a purchase shared by the family gives the same access") {
        same(access([oneTime(ownership: .familyShared), subscription(ownership: .familyShared, id: "family-sub")]), .owned)
    },
    Check(name: "a family subscription gives access until it ends") {
        same(access([subscription(ownership: .familyShared)]), .subscribed(until: at(30)))
    },
    Check(name: "a family purchase that was revoked gives none") {
        same(access([oneTime(revoked: true, ownership: .familyShared)]), .lapsed(.refunded))
    },
    Check(name: "an upgraded subscription gives nothing of its own") {
        same(access([subscription(upgraded: true)]), .lapsed(.never))
    },
    Check(name: "the subscription that replaced an upgraded one carries the access") {
        same(access([subscription(upgraded: true, id: "basic"), subscription(expires: 60, id: "plus")]), .subscribed(until: at(60)))
    },
    Check(name: "a purchase kept for good outranks a subscription") {
        same(access([subscription(), oneTime()]), .owned)
    },
    Check(name: "of two subscriptions the one that lasts longer is shown") {
        same(access([subscription(expires: 10, id: "a"), subscription(expires: 50, id: "b")]), .subscribed(until: at(50)))
    },
    Check(name: "a subscription outranks one in its grace period") {
        same(
            access([subscription(renewal: .inGracePeriod, expires: -1, graceEnds: 99, id: "g"), subscription(expires: 5, id: "s")]),
            .subscribed(until: at(5)))
    },
    Check(name: "nothing bought gives none, and says nothing was bought") { same(access([]), .lapsed(.never)) },
    Check(name: "a refund is the reason shown when nothing else gives access") {
        same(access([subscription(renewal: .expired, id: "a"), oneTime(revoked: true)]), .lapsed(.refunded))
    },
    Check(name: "offline, access lasts through the window") {
        same(access([subscription()], now: 2.9), .subscribed(until: at(30)))
    },
    Check(name: "offline, access lasts to the last moment of the window") {
        same(Entitlement.access(for: [oneTime()], trust: fresh, now: at(0).addingTimeInterval(Entitlement.offlineWindow)), .owned)
    },
    Check(name: "offline, access is gone one second after the window") {
        same(Entitlement.access(for: [oneTime()], trust: fresh, now: at(0).addingTimeInterval(Entitlement.offlineWindow + 1)),
             .lapsed(.notChecked))
    },
    Check(name: "offline beyond the window, a purchase kept for good gives none until the store answers") {
        same(access([oneTime()], now: 4), .lapsed(.notChecked))
    },
    Check(name: "offline beyond the window, a subscription gives none until the store answers") {
        same(access([subscription()], now: 10), .lapsed(.notChecked))
    },
    Check(name: "with no answer from the store ever, a purchase on the device gives none") {
        same(access([oneTime()], trust: nil), .lapsed(.never))
    },
    Check(name: "with no answer from the store ever, an unverified purchase is named") {
        same(access([oneTime(verified: false)], trust: nil), .lapsed(.unverified))
    },
    Check(name: "the hold ends one window after the store last answered") {
        Entitlement.holdEnds(fresh) == at(0).addingTimeInterval(Entitlement.offlineWindow) ? nil : "wrong end"
    },
    Check(name: "setting the clock back does not bring access back after the window") {
        // The app saw day 5 and then the clock went back to day 1.
        let trust = fresh.advancing(to: at(5))
        return same(access([subscription()], trust: trust, now: 1), .lapsed(.notChecked))
    },
    Check(name: "setting the clock back again and again gains nothing") {
        var trust = fresh
        for day in [5.0, 1.0, 0.5, 2.0, 0.0] {
            trust = trust.advancing(to: at(day))
        }
        return same(access([oneTime()], trust: trust, now: 0), .lapsed(.notChecked))
    },
    Check(name: "a clock set back does not bring back a subscription that ended") {
        let trust = fresh.advancing(to: at(8))
        return same(access([subscription(expires: 7)], trust: trust, now: 2), .lapsed(.expired))
    },
    Check(name: "a clock set before the last answer counts as the last answer") {
        same(access([subscription()], now: -9), .subscribed(until: at(30)))
    },
    Check(name: "the app never moves what it has seen back") {
        fresh.advancing(to: at(5)).advancing(to: at(2)).seen == at(5) ? nil : "seen moved back"
    },
    Check(name: "an answer from the store sets the moment, even one earlier than what was seen") {
        Trust.answered(at: at(2)) == Trust(verified: at(2), seen: at(2)) ? nil : "answered did not reset"
    },
    Check(name: "an answer from a clock that is behind takes the date the store signed") {
        Trust.answered(at: at(1), signed: at(4)) == Trust(verified: at(4), seen: at(4)) ? nil : "signed date ignored"
    },
    Check(name: "a signed date before the clock does not move the answer back") {
        Trust.answered(at: at(4), signed: at(1)) == Trust(verified: at(4), seen: at(4)) ? nil : "signed date moved it back"
    },
    Check(name: "a purchase survives being written down and read back") {
        let purchase = Purchase(
            productID: "p", kind: .subscription, purchased: at(0), expires: at(3), revoked: nil, isUpgraded: false,
            ownership: .familyShared, renewal: .inGracePeriod, graceEnds: at(4), isVerified: true, transactionID: 7, signed: "jws")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let back = try decoder.decode(Purchase.self, from: encoder.encode(purchase))
            return back == purchase ? nil : "\(back)"
        } catch {
            return "\(error)"
        }
    },
]

var failed = 0
for check in checks {
    if let problem = check.expect() {
        failed += 1
        print("FAIL \(check.name): \(problem)")
    } else {
        print("ok \(check.name)")
    }
}
exit(failed == 0 ? 0 : 1)
