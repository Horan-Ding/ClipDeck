import AppKit
import XCTest
@testable import ClipDeck

@MainActor final class FakeCommerceClient: CommerceClient {
    var values = CommerceSnapshot()
    var products = [CommerceOffer(product: .trial, displayPrice: "免费", price: 0), CommerceOffer(product: .lifetime, displayPrice: "¥38", price: 38)]
    var result: CommercePurchaseResult = .cancelled
    var failure: Error?
    var snapshotFailure: Error?
    var snapshotOverride: (() async throws -> CommerceSnapshot)?
    var finished: [UInt64] = []
    var purchased: [CommerceProduct] = []
    var restoreCalls = 0
    var continuation: AsyncStream<CommerceEvent>.Continuation?
    func offers() async throws -> [CommerceOffer] { if let failure { throw failure }; return products }
    func snapshot() async throws -> CommerceSnapshot {
        if let snapshotOverride { return try await snapshotOverride() }
        if let snapshotFailure { throw snapshotFailure }; return values
    }
    func purchase(_ product: CommerceProduct) async throws -> CommercePurchaseResult {
        purchased.append(product)
        if let failure { throw failure }
        if case .verified(let transaction) = result {
            values = CommerceSnapshot(current: transaction.revoked ? [] : [transaction], history: [transaction])
        }
        return result
    }
    func restore() async throws { restoreCalls += 1; if let failure { throw failure } }
    func updates() -> AsyncStream<CommerceEvent> { AsyncStream { continuation = $0 } }
    func finish(_ transaction: UInt64) async { finished.append(transaction) }
}

@MainActor final class CommerceTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func transaction(_ product: CommerceProduct = .trial, revoked: Bool = false, id: UInt64 = 1) -> CommerceTransaction {
        CommerceTransaction(id: id, product: product, originalPurchaseDate: start, signedDate: start, revoked: revoked)
    }
    func controller(_ client: FakeCommerceClient, now: @escaping () -> Date) -> CommerceController {
        CommerceController(enabled: true, client: client, clock: CommerceClock(defaults: nil, wall: now, uptime: { 0 }))
    }

    func testTrialRequiresExplicitActionAndExpiresAtExactlyFourteenDays() async {
        let client = FakeCommerceClient(); var now = start
        let model = controller(client, now: { now })
        await model.refresh(); await model.loadProducts()
        XCTAssertEqual(model.state, .notStarted); XCTAssertFalse(model.allowsPaidFeatures)
        XCTAssertTrue(client.purchased.isEmpty)
        client.result = .verified(transaction())
        await model.purchase(.trial)
        XCTAssertTrue(model.allowsPaidFeatures); XCTAssertEqual(client.finished, [1])
        now = start.addingTimeInterval(CommerceController.trialDuration - 1)
        XCTAssertTrue(model.allowsPaidFeatures)
        now = start.addingTimeInterval(CommerceController.trialDuration)
        // No timer or UI callback is required for enforcement.
        XCTAssertFalse(model.allowsPaidFeatures)
        model.tick(); XCTAssertEqual(model.state, .expired)
    }

    func testNewInstallAndRestoreKeepOriginalTrialStartAndExpiredTrialCannotRestart() async {
        let client = FakeCommerceClient()
        client.values = CommerceSnapshot(history: [transaction()])
        let model = controller(client, now: { self.start.addingTimeInterval(15 * 86_400) })
        await model.refresh(); await model.loadProducts(); await model.restore()
        XCTAssertEqual(model.state, .expired); XCTAssertEqual(client.restoreCalls, 1)
        await model.purchase(.trial); XCTAssertTrue(client.purchased.isEmpty)
        let reinstall = controller(client, now: { self.start.addingTimeInterval(16 * 86_400) })
        await reinstall.refresh(); XCTAssertEqual(reinstall.state, .expired)
    }

    func testLifetimeWorksAfterTrialAndRevocationRemovesUnlock() async {
        let client = FakeCommerceClient(); let model = controller(client, now: { self.start.addingTimeInterval(20 * 86_400) })
        client.values = CommerceSnapshot(history: [transaction()])
        await model.refresh(); await model.loadProducts()
        client.result = .verified(transaction(.lifetime, id: 2)); await model.purchase(.lifetime)
        XCTAssertEqual(model.state, .purchased); XCTAssertTrue(model.allowsPaidFeatures)
        client.values = CommerceSnapshot(history: [transaction(), transaction(.lifetime, revoked: true, id: 2)])
        await model.refresh(); XCTAssertFalse(model.allowsPaidFeatures)
    }

    func testRevokedTrialDoesNotResetToNewTrial() async {
        let client = FakeCommerceClient(); client.values = CommerceSnapshot(history: [transaction(revoked: true)])
        let model = controller(client, now: { self.start })
        await model.refresh(); await model.loadProducts(); await model.purchase(.trial)
        XCTAssertEqual(model.state, .revoked); XCTAssertTrue(client.purchased.isEmpty)
    }

    func testVerifiedRefundWinsOverStaleCacheButNewPurchaseStillUnlocks() async {
        let client = FakeCommerceClient(); let paid = transaction(.lifetime)
        let refund = transaction(.lifetime, revoked: true)
        let model = controller(client, now: { self.start })
        client.values = CommerceSnapshot(current: [paid], history: [refund])
        await model.refresh(); XCTAssertEqual(model.state, .revoked)
        client.values = CommerceSnapshot(current: [paid], history: [paid])
        await model.refresh(); XCTAssertEqual(model.state, .revoked)
        let repurchase = transaction(.lifetime, id: 99)
        client.values = CommerceSnapshot(current: [repurchase], history: [paid, repurchase])
        await model.refresh(); XCTAssertEqual(model.state, .purchased)
    }

    func testOlderRefreshCannotRestoreUnlockAfterRefundRefresh() async throws {
        let client = FakeCommerceClient(); let paid = transaction(.lifetime)
        let model = controller(client, now: { self.start })
        var pending: CheckedContinuation<CommerceSnapshot, Error>?
        client.snapshotOverride = { try await withCheckedThrowingContinuation { pending = $0 } }
        let old = Task { await model.refresh() }
        for _ in 0..<50 where pending == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(pending)
        client.snapshotOverride = nil
        client.values = CommerceSnapshot(history: [transaction(.lifetime, revoked: true)])
        await model.refresh(); XCTAssertEqual(model.state, .revoked)
        pending?.resume(returning: CommerceSnapshot(current: [paid], history: [paid]))
        await old.value
        XCTAssertEqual(model.state, .revoked); XCTAssertFalse(model.allowsPaidFeatures)
    }

    func testCancellationPendingAndUnverifiedNeverGrantOrFinish() async {
        for result in [CommercePurchaseResult.cancelled, .pending] {
            let client = FakeCommerceClient(); client.result = result
            let model = controller(client, now: { self.start })
            await model.refresh(); await model.loadProducts(); await model.purchase(.lifetime)
            XCTAssertFalse(model.allowsPaidFeatures); XCTAssertTrue(client.finished.isEmpty)
        }
        let client = FakeCommerceClient(); let model = controller(client, now: { self.start })
        await model.refresh(); await model.loadProducts(); client.failure = CommerceError.verification
        await model.purchase(.lifetime)
        XCTAssertFalse(model.allowsPaidFeatures); XCTAssertTrue(client.finished.isEmpty)
        XCTAssertEqual(model.message, CommerceError.verification.localizedDescription)
    }

    func testMissingAndMispricedProductsNeverOpenPurchase() async {
        let client = FakeCommerceClient()
        client.products = [CommerceOffer(product: .trial, displayPrice: "¥6", price: 6)]
        let model = controller(client, now: { self.start })
        await model.refresh(); await model.loadProducts()
        await model.purchase(.trial); await model.purchase(.lifetime)
        XCTAssertTrue(model.offers.isEmpty); XCTAssertTrue(client.purchased.isEmpty)
    }

    func testOfflineVerifiedCacheWorksEvenWhenProductLookupAndRestoreFail() async {
        let client = FakeCommerceClient(); client.values = CommerceSnapshot(current: [transaction(.lifetime)], history: [transaction(.lifetime)])
        client.failure = CommerceError.unavailable
        let model = controller(client, now: { self.start })
        await model.refresh(); await model.loadProducts(); await model.restore()
        XCTAssertEqual(model.state, .purchased); XCTAssertTrue(model.allowsPaidFeatures)
        client.snapshotFailure = CommerceError.verification
        await model.refresh(); XCTAssertFalse(model.allowsPaidFeatures)
        XCTAssertEqual(model.state, .unavailable)
    }

    func testClockRollbackCannotExtendKnownTimeAndCheckpointIsNotPurchaseFlag() {
        let suite = "CommerceTests." + UUID().uuidString; let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var wall = start; var uptime: TimeInterval = 100
        let clock = CommerceClock(defaults: defaults, wall: { wall }, uptime: { uptime })
        uptime += 100; wall = start.addingTimeInterval(-3_600)
        XCTAssertEqual(clock.now(), start.addingTimeInterval(100)); clock.checkpoint()
        let reopened = CommerceClock(defaults: defaults, wall: { wall }, uptime: { 10 })
        XCTAssertGreaterThanOrEqual(reopened.now(), start.addingTimeInterval(100))
        XCTAssertEqual(LibraryArchive.captureSettings(defaults).keys.contains(CommerceClock.checkpointKey), false)
    }

    func testLegacyBuildRemainsUnrestrictedWithoutStoreKitCalls() {
        let client = FakeCommerceClient(); let model = CommerceController(enabled: false, client: client)
        model.start(); XCTAssertTrue(model.allowsPaidFeatures); XCTAssertEqual(model.state, .unrestricted)
        XCTAssertNil(client.continuation)
        #if !APP_STORE && !COMMERCE_CANDIDATE
        XCTAssertFalse(CommerceController.applicationEnabled)
        #endif
    }

    func testTransactionUpdatesDeliverPendingApprovalAndRefund() async throws {
        let client = FakeCommerceClient(); let model = controller(client, now: { self.start })
        model.start(); defer { model.stop() }
        await model.refresh()
        let unlock = transaction(.lifetime)
        client.values = CommerceSnapshot(current: [unlock], history: [unlock])
        client.continuation?.yield(.transaction(unlock))
        for _ in 0..<50 where model.state != .purchased { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.state, .purchased)
        let refund = transaction(.lifetime, revoked: true)
        client.values = CommerceSnapshot(history: [refund]); client.continuation?.yield(.transaction(refund))
        for _ in 0..<50 where model.state != .revoked { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.state, .revoked); XCTAssertFalse(model.allowsPaidFeatures)
    }

    func testExpiredStoreRejectsMutationButKeepsCopyExportDeletionAndDeleteUndo() async throws {
        let store = ClipStore(inMemory: true)
        defer { try? store.close() }
        for _ in 0..<150 where !store.ready { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(store.ready)
        store.paidFeatureAccess = { true }
        let payload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("keep".utf8))]])
        let capture = CapturedClip(payload: payload, kind: .text, text: "keep", sourceName: "Test", sourceBundleID: "test")
        let id = try XCTUnwrap(store.insert(capture, userInitiated: true))
        let board = try XCTUnwrap(store.addBoard(name: "Keep"))
        let clip = try XCTUnwrap(store.clips.first)
        store.paidFeatureAccess = { false }
        XCTAssertNil(store.insert(capture)); XCTAssertNil(store.insert(capture, userInitiated: true))
        XCTAssertFalse(store.replace(clip, with: capture)); XCTAssertFalse(store.rename(clip, label: "blocked"))
        store.setPinned([clip], pinned: true); store.setBoard([clip], boardID: board, included: true)
        XCTAssertFalse(store.clips[0].pinned); XCTAssertTrue(store.clips[0].boardIDs.isEmpty)
        XCTAssertNil(store.addBoard(name: "Blocked")); XCTAssertEqual(store.clips[0].id, id)
        XCTAssertEqual(store.payload(for: clip), payload)
        XCTAssertEqual(try store.libraryArchive().clipCount, 1)
        XCTAssertThrowsError(try store.importLibrary(try store.libraryArchive()))
        store.delete(clip); XCTAssertTrue(store.clips.isEmpty)
        XCTAssertTrue(store.undo()); XCTAssertEqual(store.clips.count, 1)
        XCTAssertTrue(store.eraseLibrary()); XCTAssertTrue(store.clips.isEmpty)
    }

    func testCaptureStopsAtExpiryWhileExistingContentCanStillBeCopied() async throws {
        let client = FakeCommerceClient(); client.values = CommerceSnapshot(history: [transaction()])
        var now = start
        let commerce = controller(client, now: { now })
        await commerce.refresh()
        let store = ClipStore(inMemory: true); defer { try? store.close(); commerce.stop() }
        for _ in 0..<150 where !store.ready { try await Task.sleep(for: .milliseconds(20)) }
        let controller = AppController(demo: false, store: store, privacyDefaults: nil, commerce: commerce)
        controller.privacy.accept()
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        board.setString("Before expiry", forType: .string)
        controller.captureClipboard(board, source: nil)
        let clip = try XCTUnwrap(store.clips.first)
        now = start.addingTimeInterval(CommerceController.trialDuration)
        board.clearContents(); board.setString("Must not be recorded", forType: .string)
        controller.captureClipboard(board, source: nil)
        XCTAssertEqual(store.clips.count, 1); XCTAssertEqual(store.clips[0].text, "Before expiry")
        XCTAssertTrue(controller.copy(clip, to: board)); XCTAssertEqual(board.string(forType: .string), "Before expiry")
        XCTAssertEqual(try store.libraryArchive().clipCount, 1)
        XCTAssertTrue(controller.eraseLibrary()); XCTAssertTrue(store.clips.isEmpty)
        XCTAssertEqual(commerce.resolvedState, .expired)
    }
}
