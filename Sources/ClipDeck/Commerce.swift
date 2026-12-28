import Foundation
import Observation
#if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
import CloudKit
#endif

enum CommerceProduct: String, CaseIterable, Sendable {
    case trial = "dev.clipdeck.local.trial14"
    case lifetime = "dev.clipdeck.local.lifetime"
}

struct CommerceOffer: Equatable, Sendable {
    let product: CommerceProduct
    let displayPrice: String
    let price: Decimal
}

/// Only the StoreKit adapter constructs these from verified, matching transactions.
struct CommerceTransaction: Equatable, Sendable {
    let id: UInt64
    let product: CommerceProduct
    let originalPurchaseDate: Date
    let signedDate: Date
    let revoked: Bool
}

struct CommerceSnapshot: Sendable {
    var current: [CommerceTransaction] = []
    var history: [CommerceTransaction] = []
}

enum CommercePurchaseResult: Sendable {
    case verified(CommerceTransaction), pending, cancelled
}

enum CommerceEvent: Sendable {
    case transaction(CommerceTransaction), verificationFailed
}

@MainActor protocol CommerceClient: AnyObject {
    func offers() async throws -> [CommerceOffer]
    func snapshot() async throws -> CommerceSnapshot
    func purchase(_ product: CommerceProduct) async throws -> CommercePurchaseResult
    func restore() async throws
    func updates() -> AsyncStream<CommerceEvent>
    func finish(_ transaction: UInt64) async
}

enum CommerceError: LocalizedError {
    case unavailable, verification, invalidProduct, locked
    var errorDescription: String? {
        switch self {
        case .unavailable: L10n.tr("暂时无法连接 App Store，请检查网络后重试。")
        case .verification: L10n.tr("无法验证 Apple 购买凭证，请重试或恢复购买。")
        case .invalidProduct: L10n.tr("商品暂不可用，请稍后重试。不会因此扣款。")
        case .locked:
            #if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
            L10n.tr("请使用兑换码解锁。已有内容仍可查看、复制、导出和删除。")
            #else
            L10n.tr("请先开始 14 天试用或永久解锁。已有内容仍可查看、复制、导出和删除。")
            #endif
        }
    }
}

enum CommerceState: Equatable {
    case unrestricted, checking, notStarted, trial(endsAt: Date), expired, revoked, purchased, unavailable
    var allowsPaidFeatures: Bool {
        switch self { case .unrestricted, .trial, .purchased: true; default: false }
    }
}

/// StoreKit keeps the signed entitlement cache. This clock only limits local time rollback;
/// it is not a purchase flag and never goes into a library backup or CloudKit record.
@MainActor final class CommerceClock {
    static let checkpointKey = "commerce.clockHighWater.v1"
    private let wall: () -> Date
    private let uptime: () -> TimeInterval
    private let defaults: UserDefaults?
    private var highWater: Date
    private var anchorDate: Date
    private var anchorUptime: TimeInterval

    init(defaults: UserDefaults? = .standard, wall: @escaping () -> Date = { .now },
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.defaults = defaults; self.wall = wall; self.uptime = uptime
        let date = max(wall(), defaults?.object(forKey: Self.checkpointKey) as? Date ?? .distantPast)
        highWater = date; anchorDate = date; anchorUptime = uptime()
    }

    func now() -> Date {
        highWater = max(highWater, wall(), anchorDate.addingTimeInterval(max(0, uptime() - anchorUptime)))
        return highWater
    }

    func advance(to date: Date) {
        if date > now() { highWater = date; anchorDate = date; anchorUptime = uptime() }
    }

    func checkpoint() { defaults?.set(now(), forKey: Self.checkpointKey) }
}

@MainActor @Observable final class CommerceController {
    static let trialDuration: TimeInterval = 14 * 24 * 60 * 60
    nonisolated static var applicationEnabled: Bool {
        #if APP_STORE || COMMERCE_CANDIDATE || (DIRECT_LICENSE && DIRECT_DIST)
        true
        #else
        false
        #endif
    }

    let enabled: Bool
    #if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
    @ObservationIgnored private let direct = DirectLicense()
    @ObservationIgnored private var accountObserver: NSObjectProtocol?
    @ObservationIgnored private var directTask: Task<Void, Never>?
    @ObservationIgnored private var accountRevision: UInt64 = 0
    @ObservationIgnored private var nextLicenseCheck: TimeInterval = 0
    #endif
    private(set) var state: CommerceState
    private(set) var offers: [CommerceOffer] = []
    private(set) var busy = false
    private(set) var loadingProducts = false
    private(set) var message: String?
    @ObservationIgnored private let client: CommerceClient
    @ObservationIgnored private let clock: CommerceClock
    @ObservationIgnored private var snapshot = CommerceSnapshot()
    @ObservationIgnored private var hasSnapshot = false
    @ObservationIgnored private var refreshRevision: UInt64 = 0
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private var launchTask: Task<Void, Never>?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored var onAccessChange: (() -> Void)?

    init(enabled: Bool = CommerceController.applicationEnabled, client: CommerceClient? = nil,
         clock: CommerceClock? = nil) {
        self.enabled = enabled; self.client = client ?? AppleCommerceClient(); self.clock = clock ?? CommerceClock()
        state = enabled ? .checking : .unrestricted
    }

    // Evaluate time at the operation boundary, even when the app's timer was suspended.
    var allowsPaidFeatures: Bool { resolvedState.allowsPaidFeatures }
    var resolvedState: CommerceState {
        guard enabled else { return .unrestricted }
        #if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
        return direct.state
        #else
        guard hasSnapshot else { return state }
        let revokedIDs = Set(snapshot.history.filter(\.revoked).map(\.id))
        if snapshot.current.contains(where: { $0.product == .lifetime && !$0.revoked && !revokedIDs.contains($0.id) }) { return .purchased }
        let trials = snapshot.history.filter { $0.product == .trial }
        if let first = trials.min(by: { $0.originalPurchaseDate < $1.originalPurchaseDate }) {
            if first.revoked { return .revoked }
            let end = first.originalPurchaseDate.addingTimeInterval(Self.trialDuration)
            return clock.now() < end ? .trial(endsAt: end) : .expired
        }
        if snapshot.history.contains(where: { $0.product == .lifetime && $0.revoked }) { return .revoked }
        return .notStarted
        #endif
    }

    var statusText: String {
        switch state {
        case .unrestricted: L10n.tr("自用版本 · 不限时")
        case .checking: L10n.tr("正在检查购买状态…")
        case .notStarted: L10n.tr("尚未开始试用")
        case .trial(let end): L10n.fmt("试用剩余 %lld 天", max(1, Int(ceil(end.timeIntervalSince(clock.now()) / 86_400))))
        case .expired:
            #if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
            L10n.tr("7 天试用已结束")
            #else
            L10n.tr("14 天试用已结束")
            #endif
        case .revoked: L10n.tr("购买已退款或撤销")
        case .purchased: L10n.tr("已永久解锁")
        case .unavailable: L10n.tr("购买状态暂时无法验证")
        }
    }

    func offer(_ product: CommerceProduct) -> CommerceOffer? { offers.first { $0.product == product } }

    func start() {
        #if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
        guard enabled, timer == nil else { return }
        do { try direct.startTrial() } catch { message = error.localizedDescription }
        accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.directAccountChanged() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
        #else
        guard enabled, updatesTask == nil else { return }
        let events = client.updates()
        updatesTask = Task { [weak self] in
            for await event in events {
                guard let self, !Task.isCancelled else { break }
                switch event {
                case .transaction(let value):
                    self.apply(value)
                    await self.client.finish(value.id)
                case .verificationFailed:
                    self.message = CommerceError.verification.localizedDescription
                    await self.refresh()
                }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        launchTask = Task { [weak self] in
            await self?.refresh()
            await self?.loadProducts()
        }
        #endif
    }

    func stop() {
        #if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
        if let accountObserver { NotificationCenter.default.removeObserver(accountObserver) }
        accountObserver = nil
        directTask?.cancel(); directTask = nil
        accountRevision &+= 1
        if enabled { direct.checkpoint() }
        #endif
        updatesTask?.cancel(); updatesTask = nil
        launchTask?.cancel(); launchTask = nil
        timer?.invalidate(); timer = nil
        if enabled { clock.checkpoint() }
    }

    func tick() {
        let old = state
        state = resolvedState
        if enabled { clock.checkpoint() }
        #if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
        if enabled, timer != nil, !busy, ProcessInfo.processInfo.systemUptime >= nextLicenseCheck {
            direct.checkpoint()
            nextLicenseCheck = ProcessInfo.processInfo.systemUptime + 300
            directTask = Task { [weak self] in await self?.checkDirectLicense() }
        }
        #endif
        if old != state { onAccessChange?() }
    }

    #if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
    private func directAccountChanged() {
        accountRevision &+= 1
        direct.invalidateAccount()
        nextLicenseCheck = 0
        if !busy { tick() }
        else {
            let old = state
            state = resolvedState
            if old != state { onAccessChange?() }
        }
    }

    func checkDirectLicense(code: String? = nil, interactive: Bool = false) async {
        guard enabled, !busy else { return }
        let revision = accountRevision
        busy = true
        if interactive { message = nil }
        defer {
            busy = false
            tick()
        }
        do {
            let active = try await direct.verify(code: code)
            guard revision == accountRevision, !Task.isCancelled else { return }
            direct.setVerified(active)
            if interactive { message = L10n.tr(active ? "官网版已激活。" : "当前 iCloud 账号没有有效授权。") }
        } catch {
            guard revision == accountRevision, !Task.isCancelled, interactive else { return }
            message = (error as? DirectLicense.Problem)?.localizedDescription ?? L10n.tr("暂时无法检查授权，请重试。")
        }
    }
    #endif

    func loadProducts() async {
        guard enabled, !loadingProducts else { return }
        loadingProducts = true; defer { loadingProducts = false }
        do {
            let values = try await client.offers()
            // A mispriced trial must never turn the trial button into a paid purchase.
            offers = values.filter { $0.product == .trial ? $0.price == 0 : $0.price > 0 }
            if offers.count != CommerceProduct.allCases.count { message = CommerceError.invalidProduct.localizedDescription }
        } catch { offers = []; message = readable(error) }
    }

    func refresh() async {
        guard enabled else { return }
        refreshRevision &+= 1
        let revision = refreshRevision
        do {
            let result = try await client.snapshot()
            guard revision == refreshRevision else { return }
            // A verified revocation cannot be undone by an older StoreKit cache entry.
            let knownRevocations = snapshot.history.filter(\.revoked)
            snapshot = result
            for revoked in knownRevocations where !snapshot.history.contains(where: { $0.id == revoked.id && $0.revoked }) {
                snapshot.history.removeAll { $0.id == revoked.id }; snapshot.history.append(revoked)
            }
            hasSnapshot = true
            for value in result.current + result.history { clock.advance(to: value.signedDate) }
            tick()
        } catch {
            guard revision == refreshRevision else { return }
            hasSnapshot = false; state = .unavailable
            message = readable(error); onAccessChange?()
        }
    }

    func purchase(_ product: CommerceProduct) async {
        guard enabled, !busy else { return }
        tick()
        if product == .trial, state != .notStarted { return }
        if state == .purchased { return }
        guard offer(product) != nil else { message = CommerceError.invalidProduct.localizedDescription; return }
        busy = true; message = nil; defer { busy = false }
        do {
            switch try await client.purchase(product) {
            case .cancelled: message = L10n.tr("已取消，未解锁新功能。")
            case .pending: message = L10n.tr("交易等待 Apple 批准，批准后会自动更新；当前尚未解锁。")
            case .verified(let value):
                guard value.product == product else { throw CommerceError.verification }
                apply(value)
                await client.finish(value.id)
                if allowsPaidFeatures {
                    message = L10n.tr(product == .trial ? "14 天试用已开始，不会自动扣费。" : "感谢支持，已永久解锁。")
                }
            }
        } catch { message = readable(error) }
    }

    func restore() async {
        guard enabled, !busy else { return }
        busy = true; message = nil; defer { busy = false }
        do {
            // AppStore.sync can prompt for an account; only called from the user's button.
            try await client.restore()
            await refresh()
            if state != .unavailable { message = L10n.tr(allowsPaidFeatures ? "购买状态已恢复。" : "已检查购买记录，未找到有效解锁或剩余试用。") }
        } catch { message = readable(error) }
    }

    private func apply(_ value: CommerceTransaction) {
        refreshRevision &+= 1
        snapshot.history.removeAll { $0.id == value.id }; snapshot.history.append(value)
        // The verified event is authoritative. An immediate entitlement enumeration can
        // lag a completed purchase/refund and must not overwrite this newer evidence.
        snapshot.current.removeAll { $0.product == value.product }
        if !value.revoked { snapshot.current.append(value) }
        hasSnapshot = true; clock.advance(to: value.signedDate); tick()
    }

    private func readable(_ error: Error) -> String {
        (error as? CommerceError)?.localizedDescription ?? CommerceError.unavailable.localizedDescription
    }
}
