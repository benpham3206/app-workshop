#if MODULE_COMMERCE_STOREKIT2
import Foundation
import StoreKit
import Testing
import os

@testable import {{TEST_HOST_NAME}}

/// What the app does around the entitlement rules, with no App Store. `tests/purchases/main.swift` holds the rules, one
/// table of every state. These tests hold what a person would lose if the app got the rest wrong: access that vanishes
/// or never ends, a purchase finished before it was kept, and data that goes with the access.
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

    @Test func accessSurvivesARelaunchOfflineEndsWithTheWindowAndAClockSetBackBringsNothingBack() throws {
        let store = try room()
        let moment = Moment()
        let start = moment.now
        Purchases(store: store, clock: { moment.now }).answered([bought(at: start)], at: start)

        moment.now = start.addingTimeInterval(2 * Self.day)
        let relaunched = Purchases(store: store, clock: { moment.now })
        #expect(relaunched.access == .owned, "two days offline is inside the window")
        relaunched.unreachable(nil)
        #expect(relaunched.isOffline && relaunched.access == .owned)

        moment.now = start.addingTimeInterval(Entitlement.offlineWindow + 1)
        #expect(Purchases(store: store, clock: { moment.now }).access == .lapsed(.notChecked), "the window ended")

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
