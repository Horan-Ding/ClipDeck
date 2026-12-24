#if canImport(StoreKitTest)
import StoreKit
import StoreKitTest
import AppKit
import SwiftUI
import XCTest
@testable import ClipDeck

/// Apple local StoreKit transactions only. Never uses a Sandbox or production account.
@MainActor final class StoreKitAdapterTests: XCTestCase {
    func testAppleAdapterTrialLifetimeReopenAndRefund() async throws {
        guard ProcessInfo.processInfo.environment["XIAOTIE_STOREKIT_TESTS"] == "1" else {
            throw XCTSkip("Run scripts/test-commerce-storekit.sh on libin for isolated Apple StoreKit tests")
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let session = try SKTestSession(contentsOf: root.appendingPathComponent("Configuration/Xiaotie.storekit"))
        session.disableDialogs = true; session.clearTransactions()
        defer { session.clearTransactions() }
        let client = AppleCommerceClient()
        let offers = try await client.offers()
        guard Set(offers.map(\.product)) == Set(CommerceProduct.allCases) else {
            XCTFail("Local StoreKit test service did not load the fixture; no purchase will be attempted")
            return
        }
        XCTAssertEqual(offers.first { $0.product == .trial }?.price, 0)
        _ = try await session.buyProduct(identifier: CommerceProduct.trial.rawValue)
        var localEnvironmentVerified = false
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let value) = result, value.productID == CommerceProduct.trial.rawValue {
                localEnvironmentVerified = value.environment == .xcode
            }
        }
        guard localEnvironmentVerified else { XCTFail("Refusing purchase outside the Xcode local test environment"); return }
        let trial = try await client.snapshot()
        let value = try XCTUnwrap(trial.history.first { $0.product == .trial })
        XCTAssertFalse(value.revoked)
        let clock = CommerceClock(defaults: nil, wall: { value.originalPurchaseDate.addingTimeInterval(86_400) }, uptime: { 0 })
        let model = CommerceController(enabled: true, client: client, clock: clock)
        await model.refresh(); await model.loadProducts(); model.start()
        defer { model.stop() }
        XCTAssertTrue(model.allowsPaidFeatures)
        try await capture(model, name: "trial")
        let reopened = AppleCommerceClient()
        let restored = try await reopened.snapshot()
        XCTAssertEqual(restored.history.first { $0.product == .trial }?.originalPurchaseDate, value.originalPurchaseDate)
        await model.purchase(.lifetime); XCTAssertEqual(model.state, .purchased)
        try await capture(model, name: "purchased")
        let paid = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == CommerceProduct.lifetime.rawValue })
        try session.refundTransaction(identifier: paid.identifier)
        for _ in 0..<100 where model.state == .purchased { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNotEqual(model.state, .purchased)
        // The original trial still has time left after the lifetime refund.
        XCTAssertTrue(model.allowsPaidFeatures)
        let expired = CommerceController(enabled: true, client: reopened,
            clock: CommerceClock(defaults: nil, wall: { value.originalPurchaseDate.addingTimeInterval(15 * 86_400) }, uptime: { 0 }))
        for _ in 0..<100 {
            await expired.refresh()
            if expired.state != .purchased { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        await expired.loadProducts()
        XCTAssertEqual(expired.state, .expired); XCTAssertFalse(expired.allowsPaidFeatures)
        try await capture(expired, name: "expired")
        let trialPurchase = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == CommerceProduct.trial.rawValue })
        try session.refundTransaction(identifier: trialPurchase.identifier)
        for _ in 0..<100 where model.state != .revoked { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(model.state, .revoked)
        try await capture(model, name: "revoked")
        model.stop()
        session.clearTransactions()
        let fresh = CommerceController(enabled: true, client: AppleCommerceClient(), clock: CommerceClock(defaults: nil))
        await fresh.refresh(); await fresh.loadProducts()
        fresh.start(); defer { fresh.stop() }
        XCTAssertEqual(fresh.state, .notStarted)
        try await capture(fresh, name: "start")
        await fresh.purchase(.trial)
        XCTAssertTrue(fresh.allowsPaidFeatures)
    }

    private func capture(_ commerce: CommerceController, name: String) async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 510, height: 540),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: CommerceView(commerce: commerce))
        window.contentView = view; window.center(); window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(300))
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CommerceAcceptance", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
        try JSONSerialization.data(withJSONObject: ["localStoreKitOnly": true, "noRealHistory": true,
            "state": commerce.statusText, "allowsPaidFeatures": commerce.allowsPaidFeatures], options: [.sortedKeys])
            .write(to: directory.appendingPathComponent(name + ".json"), options: .atomic)
    }
}
#endif
