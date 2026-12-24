import Foundation
import StoreKit

@MainActor final class AppleCommerceClient: CommerceClient {
    private var products: [CommerceProduct: Product] = [:]
    private var transactions: [UInt64: StoreKit.Transaction] = [:]

    func offers() async throws -> [CommerceOffer] {
        let values = try await Product.products(for: CommerceProduct.allCases.map(\.rawValue))
        products = [:]
        for value in values where value.type == .nonConsumable {
            if let id = CommerceProduct(rawValue: value.id), id == .trial ? value.price == 0 : value.price > 0 { products[id] = value }
        }
        return products.map { CommerceOffer(product: $0.key, displayPrice: $0.value.displayPrice, price: $0.value.price) }
    }

    func snapshot() async throws -> CommerceSnapshot {
        var result = CommerceSnapshot()
        for await value in StoreKit.Transaction.currentEntitlements {
            if let transaction = try verified(value) { result.current.append(transaction) }
        }
        // Include the original trial even after expiration/refund or a reinstall.
        for await value in StoreKit.Transaction.all {
            if let transaction = try verified(value) { result.history.append(transaction) }
        }
        return result
    }

    func purchase(_ product: CommerceProduct) async throws -> CommercePurchaseResult {
        guard let value = products[product] else { throw CommerceError.invalidProduct }
        switch try await value.purchase() {
        case .success(let result):
            guard let value = try verified(result), value.product == product else { throw CommerceError.verification }
            return .verified(value)
        case .userCancelled: return .cancelled
        case .pending: return .pending
        @unknown default: throw CommerceError.unavailable
        }
    }

    func restore() async throws { try await AppStore.sync() }

    func updates() -> AsyncStream<CommerceEvent> {
        AsyncStream { continuation in
            let task = Task { @MainActor [weak self] in
                // Unfinished transactions can predate this launch.
                for await result in StoreKit.Transaction.unfinished {
                    guard let self, !Task.isCancelled else { break }
                    self.yield(result, to: continuation)
                }
                for await result in StoreKit.Transaction.updates {
                    guard let self, !Task.isCancelled else { break }
                    self.yield(result, to: continuation)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func finish(_ transaction: UInt64) async {
        if let value = transactions.removeValue(forKey: transaction) { await value.finish() }
    }

    private func yield(_ result: VerificationResult<StoreKit.Transaction>, to stream: AsyncStream<CommerceEvent>.Continuation) {
        do { if let value = try verified(result) { stream.yield(.transaction(value)) } }
        catch { stream.yield(.verificationFailed) }
    }

    private func verified(_ result: VerificationResult<StoreKit.Transaction>) throws -> CommerceTransaction? {
        let value: StoreKit.Transaction
        switch result {
        case .unverified(let unsafe, _):
            guard CommerceProduct(rawValue: unsafe.productID) != nil else { return nil }
            throw CommerceError.verification
        case .verified(let transaction): value = transaction
        }
        guard let product = CommerceProduct(rawValue: value.productID) else { return nil }
        guard value.productType == .nonConsumable, value.appBundleID == Bundle.main.bundleIdentifier else { throw CommerceError.verification }
        #if APP_STORE
        guard value.environment == .production || value.environment == .sandbox else { throw CommerceError.verification }
        #endif
        transactions[value.id] = value
        return CommerceTransaction(id: value.id, product: product, originalPurchaseDate: value.originalPurchaseDate,
                                   signedDate: value.signedDate, revoked: value.revocationDate != nil)
    }
}
