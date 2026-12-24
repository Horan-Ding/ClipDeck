// Development-signed acceptance helper. Never included in the shipping app.
// Uses only the shipping StoreKit adapter, and never purchases or restores.
import Foundation
import StoreKit

@main private struct CommerceSandboxDiscovery {
    @MainActor static func main() async {
        guard Bundle.main.bundleIdentifier == "dev.clipdeck.local",
              CommandLine.arguments.contains("--discover") else { exit(2) }
        let watchdog = Task {
            try? await Task.sleep(for: .seconds(45))
            if !Task.isCancelled {
                emit(["status": "timed-out", "purchaseAttempted": false]); exit(3)
            }
        }
        defer { watchdog.cancel() }
        var report: [String: Any] = ["bundleIdentifier": "dev.clipdeck.local", "purchaseAttempted": false,
            "restoreAttempted": false, "localStoreKitFixture": false, "clipboardAccess": false, "cloudAccess": false]
        do {
            let offers = try await AppleCommerceClient().offers()
            report["status"] = Set(offers.map(\.product)) == Set(CommerceProduct.allCases) ? "all-products-found" : "products-missing"
            report["offers"] = offers.map { ["productID": $0.product.rawValue, "displayPrice": $0.displayPrice,
                                            "price": NSDecimalNumber(decimal: $0.price).stringValue] }
            if let storefront = await Storefront.current { report["storefrontCountry"] = storefront.countryCode }
        } catch {
            let failure = error as NSError
            report["status"] = "failed"; report["errorDomain"] = failure.domain; report["errorCode"] = failure.code
        }
        emit(report)
    }
    private static func emit(_ report: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            FileHandle.standardOutput.write(data); FileHandle.standardOutput.write(Data([10]))
        }
    }
}
