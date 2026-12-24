// Isolated acceptance UI; never part of the shipping target or normal clipboard app.
import AppKit
import SwiftUI
import StoreKit
import Observation

@MainActor private final class SandboxAcceptanceJournal {
    static let bundleID = "dev.clipdeck.local"
    private let formatter = ISO8601DateFormatter()
    init() { formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds] }
    func dateString(_ date: Date) -> String { formatter.string(from: date) }

    func verifiedReceipts() async -> [[String: Any]] {
        var receipts: [[String: Any]] = []
        // Include expired/revoked trials as well as current entitlements. No account,
        // transaction identifier, original JWS, or payment details are retained.
        for await result in StoreKit.Transaction.all {
            guard case .verified(let value) = result,
                  CommerceProduct(rawValue: value.productID) != nil,
                  value.appBundleID == Self.bundleID, value.productType == .nonConsumable else { continue }
            let environment = value.environment == .sandbox ? "sandbox" : value.environment == .production ? "production" : value.environment == .xcode ? "xcode" : "other"
            receipts.append(["productID": value.productID, "verification": "verified", "environment": environment,
                "sandbox": value.environment == .sandbox,
                "originalPurchaseDate": formatter.string(from: value.originalPurchaseDate),
                "signedDate": formatter.string(from: value.signedDate), "revoked": value.revocationDate != nil])
        }
        return receipts.sorted {
            let left = ($0["productID"] as? String ?? "") + ($0["originalPurchaseDate"] as? String ?? "")
            let right = ($1["productID"] as? String ?? "") + ($1["originalPurchaseDate"] as? String ?? "")
            return left < right
        }
    }

    func append(action: String, phase: String, operation: UUID, product: CommerceProduct? = nil,
                result: String? = nil, receipts: [[String: Any]] = [], fields: [String: Any] = [:]) {
        var event = fields
        event["timestamp"] = formatter.string(from: .now)
        event["operationID"] = operation.uuidString
        event["action"] = action; event["phase"] = phase
        event["receipts"] = receipts
        if let product { event["productID"] = product.rawValue }
        if let result { event["result"] = result }
        do {
            let file = try folder().appendingPathComponent("actions.jsonl")
            if !FileManager.default.fileExists(atPath: file.path) {
                guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
                    else { throw CocoaError(.fileWriteUnknown) }
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            var data = try JSONSerialization.data(withJSONObject: event, options: [.sortedKeys])
            data.append(10); try handle.write(contentsOf: data)
        } catch { FileHandle.standardError.write(Data("Acceptance journal unavailable\n".utf8)) }
    }

    func errorFields(_ failure: Error) -> [String: Any] {
        let error = failure as NSError
        var fields: [String: Any] = ["errorDomain": safeDomain(error.domain), "errorCode": error.code]
        if let details = storeKitDetails(failure) {
            fields["storeKitErrorCase"] = details.name
            fields["errorReason"] = details.reason
            if let underlying = details.underlying {
                fields["underlyingErrors"] = underlyingFields(underlying)
            }
        }
        return fields
    }

    func errorSummary(_ failure: Error) -> String {
        let error = failure as NSError
        guard let details = storeKitDetails(failure) else {
            return "\(safeDomain(error.domain)) / \(error.code)"
        }
        var summary = "\(details.name)：\(details.reason)"
        if let underlying = details.underlying {
            let value = underlying as NSError
            summary += "；\(safeDomain(value.domain)) / \(value.code)"
        }
        return summary
    }

    private func storeKitDetails(_ failure: Error) -> (name: String, reason: String, underlying: Error?)? {
        guard let value = failure as? StoreKitError else { return nil }
        if #available(macOS 15.4, *), case .unsupported = value {
            return ("unsupported", "当前操作不受支持", nil)
        }
        // Classify the Swift enum itself. NSError's numeric bridge is not a
        // documented mapping to StoreKitError cases or legacy SKError codes.
        switch value {
        case .unknown: return ("unknown", "StoreKit 未提供具体分类", nil)
        case .userCancelled: return ("userCancelled", "Apple 操作已取消", nil)
        case .networkError(let underlying): return ("networkError", "网络连接错误", underlying)
        case .systemError(let underlying): return ("systemError", "Apple 系统服务错误", underlying)
        case .notAvailableInStorefront: return ("notAvailableInStorefront", "当前商店不可用", nil)
        case .notEntitled: return ("notEntitled", "当前 App 或操作没有有效授权", nil)
        default: return ("unrecognizedStoreKitCase", "当前诊断器尚未分类的 StoreKit 错误", nil)
        }
    }

    private var allowedErrorDomains: Set<String> {
        ["StoreKit.StoreKitError", "SKErrorDomain", "ASDErrorDomain", "AMSErrorDomain",
         "NSURLErrorDomain", "kCFErrorDomainCFNetwork", "NSCocoaErrorDomain",
         "NSPOSIXErrorDomain", "NSOSStatusErrorDomain", "SSServerErrorDomain", "SSErrorDomain",
         "AKAuthenticationError", "AKAppleIDAuthenticationError", "ACErrorDomain",
         String(reflecting: CommerceError.self)]
    }

    private func safeDomain(_ domain: String) -> String {
        allowedErrorDomains.contains(domain) ? domain : "other-error-domain"
    }

    private func underlyingFields(_ failure: Error) -> [[String: Any]] {
        var result: [[String: Any]] = []
        var value = failure as NSError
        // Follow only this exact standard key, through known system domains,
        // to at most three levels. Never serialize descriptions or userInfo.
        for depth in 1...3 {
            result.append(["depth": depth, "domain": safeDomain(value.domain), "code": value.code])
            guard depth < 3, allowedErrorDomains.contains(value.domain),
                  let next = value.userInfo[NSUnderlyingErrorKey] as? NSError else { break }
            value = next
        }
        return result
    }

    func folder() throws -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CommerceSandboxAcceptance", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        return folder
    }
}

@MainActor private final class SandboxGateClient: CommerceClient {
    let base = AppleCommerceClient()
    let journal: SandboxAcceptanceJournal
    var ready = false
    init(journal: SandboxAcceptanceJournal) { self.journal = journal }
    func offers() async throws -> [CommerceOffer] { try await base.offers() }
    func snapshot() async throws -> CommerceSnapshot {
        guard ready else { throw CommerceError.unavailable }
        return try await base.snapshot()
    }
    func purchase(_ product: CommerceProduct) async throws -> CommercePurchaseResult {
        let operation = UUID()
        journal.append(action: "purchase", phase: "start", operation: operation, product: product,
                       fields: ["sandboxGateOpen": ready])
        guard ready else {
            journal.append(action: "purchase", phase: "end", operation: operation, product: product, result: "blocked-unverified-sandbox")
            throw CommerceError.unavailable
        }
        let before = await journal.verifiedReceipts()
        journal.append(action: "purchase", phase: "before-call", operation: operation, product: product, receipts: before)
        guard ready else {
            journal.append(action: "purchase", phase: "end", operation: operation, product: product,
                           result: "blocked-unverified-sandbox", receipts: before)
            throw CommerceError.unavailable
        }
        do {
            let outcome = try await base.purchase(product)
            let after = await journal.verifiedReceipts()
            let result: String
            var fields: [String: Any] = [:]
            switch outcome {
            case .cancelled: result = "cancelled"
            case .pending: result = "pending"
            case .verified(let value):
                result = "verified"
                let verifiedResult: [String: Any] = ["productID": value.product.rawValue,
                    "originalPurchaseDate": journal.dateString(value.originalPurchaseDate), "revoked": value.revoked]
                fields["adapterVerifiedResult"] = verifiedResult
            }
            journal.append(action: "purchase", phase: "end", operation: operation, product: product,
                           result: result, receipts: after, fields: fields)
            return outcome
        } catch {
            let after = await journal.verifiedReceipts()
            journal.append(action: "purchase", phase: "end", operation: operation, product: product,
                           result: "failed", receipts: after, fields: journal.errorFields(error))
            throw error
        }
    }
    func restore() async throws {
        let operation = UUID()
        journal.append(action: "restore", phase: "start", operation: operation,
                       fields: ["sandboxGateOpen": ready])
        guard ready else {
            journal.append(action: "restore", phase: "end", operation: operation, result: "blocked-unverified-sandbox")
            throw CommerceError.unavailable
        }
        let before = await journal.verifiedReceipts()
        journal.append(action: "restore", phase: "before-call", operation: operation, receipts: before)
        guard ready else {
            journal.append(action: "restore", phase: "end", operation: operation,
                           result: "blocked-unverified-sandbox", receipts: before)
            throw CommerceError.unavailable
        }
        do {
            try await base.restore()
            let after = await journal.verifiedReceipts()
            journal.append(action: "restore", phase: "end", operation: operation, result: "completed", receipts: after)
        } catch {
            let after = await journal.verifiedReceipts()
            journal.append(action: "restore", phase: "end", operation: operation,
                           result: "failed", receipts: after, fields: journal.errorFields(error))
            throw error
        }
    }
    func updates() -> AsyncStream<CommerceEvent> {
        ready ? base.updates() : AsyncStream { $0.finish() }
    }
    func finish(_ transaction: UInt64) async { await base.finish(transaction) }
}

@MainActor @Observable private final class SandboxAcceptanceModel {
    let gate: SandboxGateClient
    let commerce: CommerceController
    let journal: SandboxAcceptanceJournal
    var ready = false
    var busy = false
    var message = "先验证 Apple 沙盒环境。验证通过前，购买和恢复按钮保持禁用。"
    private var recordRevision: UInt64 = 0

    init() {
        let journal = SandboxAcceptanceJournal()
        self.journal = journal
        let gate = SandboxGateClient(journal: journal)
        self.gate = gate
        commerce = CommerceController(enabled: true, client: gate, clock: CommerceClock(defaults: nil))
        commerce.onAccessChange = { [weak self] in Task { await self?.record() } }
    }

    func verify(refreshCredentials: Bool = false) async {
        guard !busy, !commerce.busy else { return }
        busy = true; defer { busy = false }
        commerce.stop()
        gate.ready = false
        ready = false
        let operation = UUID()
        let action = refreshCredentials ? "refresh-sandbox-receipt" : "verify-sandbox"
        journal.append(action: action, phase: "start", operation: operation, fields: ["sandboxGateOpen": false])
        message = refreshCredentials ? "正在刷新 Apple 下载凭证。如出现登录框，请使用专用 Sandbox 测试账号。" : "正在读取 Apple 沙盒凭证。首次安装缺少凭证时，请使用“登录/刷新沙盒凭证”。"
        var stage = "app-identity"
        do {
            guard Bundle.main.bundleIdentifier == SandboxAcceptanceJournal.bundleID else { throw CommerceError.verification }
            stage = "app-receipt"
            let download: VerificationResult<AppTransaction>
            if refreshCredentials { download = try await AppTransaction.refresh() }
            else { download = try await AppTransaction.shared }
            guard case .verified(let transaction) = download,
                  transaction.bundleID == SandboxAcceptanceJournal.bundleID, transaction.environment == .sandbox else {
                message = "未得到已验证的 Sandbox 凭证，交易功能保持禁用。"
                journal.append(action: action, phase: "end", operation: operation, result: "blocked", fields: ["stage": stage])
                await record(); return
            }
            stage = "storefront"
            guard await Storefront.current?.countryCode == "CHN" else {
                message = "测试商店尚未切到中国大陆。请用中国区 Sandbox 测试账号登录后重新验证。"
                journal.append(action: action, phase: "end", operation: operation, result: "blocked", fields: ["stage": stage, "appEnvironment": "sandbox"])
                await record(); return
            }
            stage = "product-prices"
            let offers = try await gate.offers()
            guard offers.first(where: { $0.product == .trial })?.price == 0,
                  offers.first(where: { $0.product == .lifetime })?.price == 68 else {
                message = "实际商品价格尚未匹配中国区免费试用 / ¥68 买断，交易功能保持禁用。"
                journal.append(action: action, phase: "end", operation: operation, result: "blocked", fields: ["stage": stage, "appEnvironment": "sandbox", "storefront": "CHN"])
                await record(); return
            }
            gate.ready = true; ready = true
            message = "已验证 Sandbox · 中国大陆 · 试用免费 / 永久解锁 ¥68。"
            commerce.start()
            await commerce.refresh(); await commerce.loadProducts()
            let receipts = await journal.verifiedReceipts()
            journal.append(action: action, phase: "end", operation: operation, result: "verified", receipts: receipts,
                           fields: ["sandboxGateOpen": true, "appEnvironment": "sandbox", "storefront": "CHN", "trialPriceCNY": 0, "lifetimePriceCNY": 68])
            await record()
        } catch {
            message = "Apple 沙盒验证未完成（\(journal.errorSummary(error))）。交易功能保持禁用。"
            var fields = journal.errorFields(error); fields["stage"] = stage
            journal.append(action: action, phase: "end", operation: operation, result: "failed", fields: fields)
            await record()
        }
    }

    func record() async {
        recordRevision &+= 1
        let revision = recordRevision
        let gateOpen = ready
        let status = message, commerceStatus = commerce.statusText, commerceMessage = commerce.message ?? ""
        let allowsPaidFeatures = commerce.allowsPaidFeatures
        var receipts: [[String: Any]] = []
        if gateOpen { receipts = await journal.verifiedReceipts() }
        guard revision == recordRevision else { return }
        let report: [String: Any] = ["recordedAt": ISO8601DateFormatter().string(from: .now),
            "sandboxVerified": gateOpen, "status": status, "commerceStatus": commerceStatus,
            "commerceMessage": commerceMessage, "allowsPaidFeatures": allowsPaidFeatures,
            "receipts": receipts, "actionJournal": "actions.jsonl", "clipboardAccess": false,
            "cloudAccess": false, "localStoreKitFixture": false]
        journal.append(action: "commerce-state", phase: "observed", operation: UUID(), receipts: receipts,
                       fields: ["sandboxGateOpen": gateOpen, "commerceStatus": commerceStatus,
                                "commerceMessage": commerceMessage, "allowsPaidFeatures": allowsPaidFeatures])
        do {
            let file = try journal.folder().appendingPathComponent("current.json")
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { FileHandle.standardError.write(Data("Acceptance report unavailable\n".utf8)) }
    }
}

private struct SandboxAcceptanceView: View {
    @Bindable var model: SandboxAcceptanceModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("小贴 · Sandbox 交易验收", systemImage: "testtube.2").font(.headline)
            Text(model.message).font(.callout).foregroundStyle(model.ready ? Color.green : Color.secondary)
            HStack {
                Button(model.busy ? "正在验证…" : "验证沙盒环境") { Task { await model.verify() } }
                Button("登录/刷新沙盒凭证") { Task { await model.verify(refreshCredentials: true) } }
            }.disabled(model.busy || model.commerce.busy)
            Text("首次开发签名安装缺少下载凭证时，可主动刷新并完成 Apple 的 Sandbox 登录。原始账号、密码和支付信息不会写入验收记录。")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            CommerceView(commerce: model.commerce).disabled(!model.ready || model.busy)
        }.padding(16).frame(width: 550, height: 700)
    }
}

@MainActor private final class SandboxAcceptanceDelegate: NSObject, NSApplicationDelegate {
    let model = SandboxAcceptanceModel()
    var window: NSWindow?
    private var didRunLaunchVerification = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 550, height: 700),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "小贴 · Sandbox 交易验收"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SandboxAcceptanceView(model: model))
        self.window = window
        window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        if CommandLine.arguments.contains("--verify-on-launch"), !didRunLaunchVerification {
            didRunLaunchVerification = true
            Task { await model.verify(refreshCredentials: false) }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { model.commerce.stop() }
}

@main private struct SandboxAcceptanceApp {
    @MainActor static func main() {
        let delegate = SandboxAcceptanceDelegate()
        let app = NSApplication.shared
        app.delegate = delegate; app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
