#if MODULE_COMMERCE_STOREKIT2
import Foundation
import StoreKit
import Testing
import os

@testable import {{TEST_HOST_NAME}}

/// What a person would lose if the app got a purchase wrong, with no App Store: access they paid for that vanishes, access
/// that never ends, a purchase finished before it was kept, and data that goes with the access.
struct PurchasesTests {
    /// A clock the test moves.
    nonisolated final class Moment: Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_800_000_000))
        var now: Date {
            get { lock.withLock { $0 } }
            set { lock.withLock { $0 = newValue } }
        }
    }

    static let day: TimeInterval = 24 * 60 * 60

    /// A folder of its own, so a test never reads the app's real purchases.
    private func room() throws -> PurchaseStore {
        let support = URL.temporaryDirectory.appending(path: "purchases-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return PurchaseStore(file: support.appending(path: Store.purchases.file!))
    }

    private func bought(at date: Date) -> Purchase {
        Purchase(productID: "sample.plus", kind: .oneTime, purchased: date, transactionID: 1, signedDate: date, signed: "jws")
    }

    private func subscription(_ renewal: Purchase.Renewal? = .subscribed, days: Double = 30, grace: Double? = nil) -> Purchase {
        let start = Moment().now
        var purchase = bought(at: start)
        (purchase.productID, purchase.kind, purchase.renewal) = ("sample.monthly", .subscription, renewal)
        purchase.expires = start.addingTimeInterval(days * Self.day)
        purchase.graceEnds = grace.map { start.addingTimeInterval($0 * Self.day) }
        return purchase
    }

    /// The App Store answered on day 0. Each row says what a person has on a later day with the device offline since.
    @Test func everyPurchaseGivesWhatWasPaidForAndNoMore() {
        let start = Moment().now
        let on = { (day: Double) in start.addingTimeInterval(day * Self.day) }
        let once = bought(at: start)
        var (refunded, forged, replaced) = (once, once, subscription())
        (refunded.revoked, forged.isVerified, replaced.isUpgraded) = (start, false, true)
        let rows: [(name: String, purchases: [Purchase], seen: Double, day: Double, access: Access)] = [
            ("bought once, offline for a year", [once], 0, 365, .owned),
            ("subscribed, offline to the last paid day", [subscription()], 0, 29.9, .subscribed(until: on(30))),
            ("the period ended offline, and it may have renewed", [subscription()], 0, 31, .unconfirmed(until: on(33))),
            ("the days after the period are over", [subscription()], 0, 33, .lapsed(.notChecked)),
            ("the clock set back after they ended", [subscription()], 40, 1, .lapsed(.notChecked)),
            ("the App Store said it expired", [subscription(.expired)], 0, 0, .lapsed(.expired)),
            ("it had ended when the App Store answered", [subscription(days: -1)], 0, 0, .lapsed(.expired)),
            ("a failed payment, in the grace period", [subscription(.inGracePeriod, days: -1, grace: 6)], 0, 5, .inGrace(until: on(6))),
            ("a failed payment, after it", [subscription(.inGracePeriod, days: -1, grace: 6)], 0, 6, .lapsed(.billingRetry)),
            ("a failed payment with no grace period", [subscription(.inBillingRetryPeriod, days: -1)], 0, 0, .lapsed(.billingRetry)),
            ("refunded", [refunded], 0, 0, .lapsed(.refunded)),
            ("a subscription the App Store revoked", [subscription(.revoked)], 0, 0, .lapsed(.refunded)),
            ("a signature that did not check out", [forged], 0, 0, .lapsed(.unverified)),
            ("that and a true one", [forged, subscription()], 0, 0, .subscribed(until: on(30))),
            ("replaced by a higher level", [replaced], 0, 0, .lapsed(.never)),
            ("nothing bought", [], 0, 0, .lapsed(.never)),
        ]
        for row in rows {
            let trust = Trust.answered(at: start).advancing(to: on(row.seen))
            #expect(Entitlement.access(for: row.purchases, trust: trust, now: on(row.day)) == row.access, Comment(rawValue: row.name))
        }
        #expect(Entitlement.access(for: [once], trust: nil, now: start) == .lapsed(.never), "the App Store never answered")
    }

    @Test func whatWasPaidForSurvivesARelaunchOfflineAndAClockSetBackBringsNothingBack() throws {
        let store = try room()
        let moment = Moment()
        let start = moment.now
        let end = start.addingTimeInterval(30 * Self.day)
        Purchases(store: store, clock: { moment.now }).answered([subscription()], at: start)

        moment.now = start.addingTimeInterval(20 * Self.day)
        let relaunched = Purchases(store: store, clock: { moment.now })
        #expect(relaunched.access == .subscribed(until: end), "twenty days offline is inside the paid period")
        relaunched.unreachable(nil)
        #expect(relaunched.isOffline && relaunched.access == .subscribed(until: end))

        moment.now = end.addingTimeInterval(Entitlement.offlineWindow + 1)
        #expect(Purchases(store: store, clock: { moment.now }).access == .lapsed(.notChecked), "the paid period and the days after it ended")

        // The clock is set back to a day the person had access. The app saw the later moment and kept it.
        moment.now = start.addingTimeInterval(Self.day)
        #expect(Purchases(store: store, clock: { moment.now }).access == .lapsed(.notChecked))
    }

    @Test func aPurchaseIsFinishedOnlyWhenItIsKeptAndAnUnverifiedOneIsNeverKept() throws {
        let store = try room()
        let moment = Moment()
        let app = Purchases(store: store, clock: { moment.now })

        var forged = bought(at: moment.now)
        forged.isVerified = false
        #expect(app.record(forged) == false, "not finished, so the App Store sends it again")
        #expect(app.access == .lapsed(.unverified))
        #expect(Purchases(store: store, clock: { moment.now }).purchases.isEmpty, "never written")

        #expect(app.record(bought(at: moment.now)), "true means it is on disk, so the transaction may finish")
        #expect(app.access == .owned, "a first purchase gives access at once")

        app.stopWriting()
        var other = bought(at: moment.now)
        other.productID = "sample.other"
        other.transactionID = 2
        #expect(app.record(other) == false, "a record that cannot be written is not finished")
        #expect(app.access == .owned)
    }

    @Test func aRefundTakesAccessAwayAndALateOldRecordCannotGiveItBack() throws {
        let store = try room()
        let moment = Moment()
        let start = moment.now
        let app = Purchases(store: store, clock: { moment.now })
        let original = bought(at: start)
        app.answered([original], at: start)
        var refunded = original
        refunded.revoked = start.addingTimeInterval(Self.day)
        refunded.signedDate = start.addingTimeInterval(Self.day)

        app.record(refunded)
        app.record(original)  // The App Store delivers the first record late.
        #expect(app.access == .lapsed(.refunded))

        // A refund that arrived while the app was closed: the App Store's next answer no longer names the purchase.
        app.answered([], at: start.addingTimeInterval(Self.day))
        #expect(app.access == .lapsed(.never))
        #expect(Purchases(store: store, clock: { moment.now }).purchases.isEmpty)
    }

    @Test func theExportOutlivesAccessAndEraseEverythingKeepsWhatThePersonHolds() async throws {
        let app = try YourDataTests.Sandbox()
        let moment = Moment()
        let kept = PurchaseStore(file: app.storage.url(Store.purchases.file!))
        let model = Purchases(store: kept, clock: { moment.now })
        var refunded = bought(at: moment.now)
        refunded.revoked = moment.now
        model.answered([refunded], at: moment.now)
        #expect(model.access == .lapsed(.refunded))

        let data = try ExportFile(storage: app.storage).data(exported: moment.now)
        let export = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let record = try #require(export["purchases"] as? [String: Any])
        #expect((record["purchases"] as? [[String: Any]])?.first?["productID"] as? String == "sample.plus")

        model.answered([bought(at: moment.now)], at: moment.now)
        var holdings = Holdings(task: FirstTask(store: app.results) { "new" }, storage: app.storage, crashReports: app.reports)
        holdings.purchases = model
        let eraser = Eraser()
        await eraser.erase(holdings)

        #expect(eraser.phase == .idle)
        #expect(try app.files() == [], "Erase Everything left the record")
        #expect(model.access == .owned, "what the person bought stays in use")
        model.advance()
        #expect(try app.files() == [], "nothing writes the record back until the next launch")
    }

    @Test func aCanceledOrFailedPurchaseTakesNothingAwayAndCancelingSaysNothing() async throws {
        let store = try room()
        let moment = Moment()
        let app = Purchases(store: store, clock: { moment.now })
        app.answered([bought(at: moment.now)], at: moment.now)

        app.began()
        await app.completed(.success(.userCancelled))
        #expect(app.phase == .idle && app.problem == nil)
        app.began()
        await app.completed(.failure(StoreKitError.userCancelled))
        #expect(app.phase == .idle && app.problem == nil)

        app.began()
        await app.completed(.success(.pending))
        #expect(app.phase == .waiting)
        app.dismiss()

        app.began()
        await app.completed(.failure(CocoaError(.fileReadUnknown)))
        #expect(app.phase == .failed && app.problem == .purchase)
        #expect(app.access == .owned)
    }
}
#endif
