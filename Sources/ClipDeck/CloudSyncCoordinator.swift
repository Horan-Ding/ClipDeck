import Foundation
import CloudKit

struct CloudSyncOptions {
    var zoneName = "XiaotieSync-v2"
    var migrateLegacy = true
    var automaticallySync = true
    var backgroundInterval: TimeInterval = 30
    var visibleInterval: TimeInterval = 5

    static func applicationDefaults(info: [String: Any]? = Bundle.main.infoDictionary) -> Self {
        var options = Self()
        if info?["XiaotieSandboxCandidate"] as? Bool == true {
            options.zoneName = "XiaotieSandbox-v1"
            options.migrateLegacy = false
        }
        if info?["CloudKitEnvironment"] as? String == "Production" { options.migrateLegacy = false }
        return options
    }
}

enum CloudFetchPolicy {
    static func recordOptions(_ requested: CKSyncEngine.FetchChangesOptions, ownedZone: CKRecordZone.ID) -> CKSyncEngine.FetchChangesOptions {
        var result = requested
        let zones = requested.scope.contains(ownedZone) ? [ownedZone] : []
        result.scope = .zoneIDs(zones)
        result.prioritizedZoneIDs = zones
        return result
    }
}

/// One cloud writer. User actions can send/fetch immediately instead of waiting for automatic scheduling.
@MainActor final class CloudSyncCoordinator: NSObject, CKSyncEngineDelegate, @unchecked Sendable {
    private let cloud: CKContainer
    private let database: CKDatabase
    private let journal: CloudSyncJournal
    private let root: URL
    private let options: CloudSyncOptions
    private let identity: CloudSyncIdentity
    let zoneID: CKRecordZone.ID
    private let status: (String) -> Void
    private let changed: () -> Void
    private var engine: CKSyncEngine?
    private var startup: Task<Bool, Never>?
    private var operation: Task<Bool, Never>?
    private var debounce: Task<Void, Never>?
    private var poller: Task<Void, Never>?
    private var accountObserver: NSObjectProtocol?
    private var stopped = false
    private var visible = false
    private var needsFetch = false
    private var needsSend = false
    private var importFailed = false
    private var lastFailure: Error?
    private var retryAfter = Date.distantPast
    private var failures = 0
    private var prepared: [String: URL] = [:]
    private var blockedRecords: Set<String> = []
    private var resolvedSendFailures = 0
    private var assetRoot: URL { root.appendingPathComponent(".cksync-assets/" + Data(options.zoneName.utf8).syncDigest, isDirectory: true) }
    private var stateKey: String { "engineState:" + identity.key }
    private var wakeSubscriptionID: String { "xiaotie.wakeup." + options.zoneName }

    init(identifier: String, journal: CloudSyncJournal, root: URL, options: CloudSyncOptions,
         status: @escaping (String) -> Void, changed: @escaping () -> Void) {
        cloud = CKContainer(identifier: identifier)
        database = cloud.privateCloudDatabase
        self.journal = journal; self.root = root; self.options = options
        identity = CloudSyncIdentity.application(zone: options.zoneName)
            ?? CloudSyncIdentity(container: identifier, environment: .development, zone: options.zoneName)
        zoneID = CKRecordZone.ID(zoneName: options.zoneName, ownerName: CKCurrentUserDefaultName)
        self.status = status; self.changed = changed
        super.init()
    }

    func start() {
        accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.stopped else { return }
                self.retryAfter = .distantPast
                let startup = self.startup
                startup?.cancel()
                _ = await startup?.value
                if let engine = self.engine { await engine.cancelOperations() }
                self.engine = nil
                if self.options.automaticallySync { _ = await self.synchronize() }
            }
        }
        schedulePoller()
        if options.automaticallySync { Task { [weak self] in _ = await self?.synchronize() } }
    }

    func stop() {
        stopped = true
        startup?.cancel(); operation?.cancel(); debounce?.cancel(); poller?.cancel()
        if let accountObserver { NotificationCenter.default.removeObserver(accountObserver) }
        accountObserver = nil
        if let engine { Task { await engine.cancelOperations() } }
        engine = nil
    }

    func localChangesCommitted() {
        needsSend = true
        guard options.automaticallySync else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            _ = await self?.synchronize(fetch: false)
        }
    }

    func setVisible(_ value: Bool) {
        visible = value
        schedulePoller()
        if value { Task { [weak self] in _ = await self?.synchronize() } }
    }

    private func schedulePoller() {
        poller?.cancel()
        guard options.automaticallySync, !stopped else { return }
        poller = Task { [weak self] in
            while let self, !Task.isCancelled, !self.stopped {
                let interval = self.visible ? self.options.visibleInterval : self.options.backgroundInterval
                do { try await Task.sleep(for: .seconds(max(2, interval))) } catch { return }
                _ = await self.synchronize()
            }
        }
    }

    private func ensureStarted() async -> Bool {
        if stopped { return false }
        if engine != nil && !importFailed { return true }
        if let startup { return await startup.value }
        let task = Task { [weak self] in await self?.boot() ?? false }
        startup = task
        let result = await task.value
        return result
    }

    private func boot() async -> Bool {
        defer { startup = nil }
        do {
            guard !stopped else { return false }
            if let engine { await engine.cancelOperations(); self.engine = nil }
            let account = try await cloud.userRecordID()
            try Task.checkCancellation()
            try journal.bindAccount(Data(account.recordName.utf8).syncDigest)
            let needsLegacyImport = try journal.control("legacyImported") == nil
            if options.migrateLegacy && needsLegacyImport {
                let migration = LegacyCloudMigration(root: root)
                let oldZone = CKRecordZone.ID(zoneName: "com.apple.coredata.cloudkit.zone", ownerName: CKCurrentUserDefaultName)
                do {
                    _ = try await database.recordZone(for: oldZone)
                    let (records, manifest) = try await migration.drain(containerIdentifier: cloud.containerIdentifier!, progress: status)
                    try journal.importLegacy(records, initialKeys: manifest.initialKeys)
                    migration.removeDrainedSnapshot()
                } catch let error as CKError where error.code == .zoneNotFound || error.code == .unknownItem {
                    try journal.setControl("legacyImported", Data([1])); try journal.context.save()
                }
                changed()
            }
            do { _ = try await database.recordZone(for: zoneID) }
            catch let error as CKError where error.code == .zoneNotFound || error.code == .unknownItem {
                if (try journal.control("zoneInitialized:" + identity.key)) != nil {
                    throw NSError(domain: "XiaotieSync", code: 2, userInfo: [NSLocalizedDescriptionKey: L10n.tr("云端同步区域已删除，已暂停同步并保留本机资料。")])
                }
                _ = try await database.save(CKRecordZone(zoneID: zoneID))
            }
            try Task.checkCancellation()
            guard !stopped else { return false }
            try journal.setControl("zoneInitialized:" + identity.key, Data([1]))
            let subscriptionKey = "wakeupSubscription:" + identity.key
            if options.automaticallySync, try journal.control(subscriptionKey) == nil {
                let subscription = CKRecordZoneSubscription(zoneID: zoneID, subscriptionID: wakeSubscriptionID)
                let notification = CKSubscription.NotificationInfo()
                notification.shouldSendContentAvailable = true
                subscription.notificationInfo = notification
                _ = try await database.save(subscription)
                try journal.setControl(subscriptionKey, Data([1]))
            }
            if importFailed { try journal.setControl(stateKey, nil) }
            try journal.context.save()
            var serialization: CKSyncEngine.State.Serialization?
            if let data = try journal.control(stateKey) { serialization = try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data) }
            var configuration = CKSyncEngine.Configuration(database: database, stateSerialization: serialization, delegate: self)
            // Our timers, local edits and silent notifications schedule explicit fetches.
            // Automatic CKSyncEngine scheduling can coalesce these into cached clean-zone no-ops.
            configuration.automaticallySync = false
            configuration.subscriptionID = "xiaotie.sync." + options.zoneName
            engine = CKSyncEngine(configuration)
            importFailed = false
            try? FileManager.default.removeItem(at: assetRoot)
            status(L10n.tr("iCloud 已连接 · 正在检查更新…"))
            return true
        } catch {
            journal.context.rollback()
            report(error)
            return false
        }
    }

    @discardableResult func synchronize(fetch: Bool = true) async -> Bool {
        guard !stopped else { return false }
        guard Date.now >= retryAfter else { return false }
        needsFetch = needsFetch || fetch
        needsSend = true
        guard await ensureStarted() else { return false }
        if let operation { return await operation.value }
        let task = Task { [weak self] in await self?.performSync() ?? false }
        operation = task
        let result = await task.value
        return result
    }

    private func performSync() async -> Bool {
        defer { operation = nil }
        guard let engine, !stopped else { return false }
        do {
            lastFailure = nil
            blockedRecords.removeAll()
            status(L10n.tr("正在同步 iCloud…"))
            var rounds = 0
            repeat {
                let fetch = needsFetch
                let send = needsSend
                needsFetch = false; needsSend = false
                if fetch {
                    // Discover database changes as well as reading cached pending zone changes.
                    // The delegate below narrows record fetches to our owned region.
                    try await engine.fetchChanges()
                }
                guard !importFailed, !stopped, self.engine === engine else { return false }
                if send {
                    enqueuePending(engine)
                    if !(try journal.pendingKeys()).isEmpty {
                        let resolvedBeforeSend = resolvedSendFailures
                        do { try await engine.sendChanges() }
                        catch let error as CKError where error.code == .partialFailure && resolvedSendFailures > resolvedBeforeSend && lastFailure == nil {
                            // The SDK reports the failed batch even when its conflicts were merged.
                            // Send again with the newly-fetched server tags before reporting success.
                            needsSend = true
                        }
                    }
                }
                try Task.checkCancellation()
                rounds += 1
            } while (needsFetch || needsSend) && rounds < 8
            if let lastFailure { throw lastFailure }
            let remaining = try journal.pendingKeys().count
            if remaining > 0 {
                status(L10n.fmt("iCloud 已连接 · 还有 %lld 项等待上传", remaining))
                return false
            }
            failures = 0; retryAfter = .distantPast
            status(L10n.fmt("iCloud · 最近同步 %@", Date.now.formatted(date: .omitted, time: .shortened)))
            changed()
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func enqueuePending(_ engine: CKSyncEngine) {
        guard !stopped, self.engine === engine else { return }
        do {
            let changes = try journal.pendingKeys().filter { !blockedRecords.contains($0) }
                .map { CKSyncEngine.PendingRecordZoneChange.saveRecord(CKRecord.ID(recordName: $0, zoneID: zoneID)) }
            engine.state.add(pendingRecordZoneChanges: changes)
        } catch { report(error) }
    }

    private func report(_ error: Error) {
        if stopped || error is CancellationError { return }
        lastFailure = error
        failures += 1
        let suggested = (error as? CKError)?.retryAfterSeconds ?? min(60, pow(2, Double(min(failures, 6))))
        retryAfter = .now.addingTimeInterval(max(2, suggested))
        status(L10n.fmt("同步暂未完成：%@", error.localizedDescription))
    }

    nonisolated func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        await receive(event, engine: syncEngine)
    }

    nonisolated func nextFetchChangesOptions(_ context: CKSyncEngine.FetchChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.FetchChangesOptions {
        await scopedFetchOptions(context.options, engine: syncEngine)
    }

    private func scopedFetchOptions(_ requested: CKSyncEngine.FetchChangesOptions, engine source: CKSyncEngine) -> CKSyncEngine.FetchChangesOptions {
        guard !stopped, engine === source else { return CKSyncEngine.FetchChangesOptions(scope: .zoneIDs([])) }
        return CloudFetchPolicy.recordOptions(requested, ownedZone: zoneID)
    }

    private func receive(_ event: CKSyncEngine.Event, engine source: CKSyncEngine) async {
        guard !stopped, engine === source else { return }
        do {
            switch event {
            case .stateUpdate(let update):
                if !importFailed {
                    try journal.setControl(stateKey, JSONEncoder().encode(update.stateSerialization))
                    try journal.context.save()
                }
            case .accountChange(let change):
                do {
                    let user: CKRecord.ID
                    switch change.changeType {
                    case .signIn(let currentUser), .switchAccounts(_, let currentUser): user = currentUser
                    case .signOut: throw SyncDataError.accountChanged
                    @unknown default: throw SyncDataError.accountChanged
                    }
                    try journal.bindAccount(Data(user.recordName.utf8).syncDigest)
                } catch {
                    self.engine = nil
                    Task { await source.cancelOperations() }
                    throw error
                }
            case .fetchedRecordZoneChanges(let changes):
                do {
                    for change in changes.modifications where change.record.recordID.zoneID == zoneID && change.record.recordType == SyncRecordCodec.recordType {
                        try journal.apply(change.record)
                    }
                    for deletion in changes.deletions where deletion.recordID.zoneID == zoneID {
                        try journal.applyHardDeletion(deletion.recordID.recordName)
                    }
                } catch {
                    journal.context.rollback()
                    importFailed = true
                    try journal.setControl(stateKey, nil); try journal.context.save()
                    throw error
                }
                changed()
            case .fetchedDatabaseChanges(let changes):
                if changes.deletions.contains(where: { $0.zoneID == zoneID }) {
                    importFailed = true
                    throw NSError(domain: "XiaotieSync", code: 2, userInfo: [NSLocalizedDescriptionKey: L10n.tr("云端同步区域已删除，已暂停同步并保留本机资料。")])
                }
            case .sentRecordZoneChanges(let changes):
                for record in changes.savedRecords {
                    try journal.acknowledge(record)
                    clearAssets(record)
                }
                for failure in changes.failedRecordSaves {
                    clearAssets(failure.record)
                    do {
                        if failure.error.code == .serverRecordChanged {
                            let server = try await database.record(for: failure.record.recordID)
                            try journal.apply(server)
                            resolvedSendFailures += 1
                            needsSend = true
                        } else if failure.error.code == .unknownItem,
                                  let data = try journal.metadata(failure.record.recordID.recordName)?.value(forKey: "systemFields") as? Data,
                                  SyncRecordCodec.restoreSystemFields(data)?.recordChangeTag != nil {
                            try journal.applyHardDeletion(failure.record.recordID.recordName)
                            resolvedSendFailures += 1
                            needsSend = true
                        } else { throw failure.error }
                    } catch {
                        blockedRecords.insert(failure.record.recordID.recordName)
                        source.state.remove(pendingRecordZoneChanges: [.saveRecord(failure.record.recordID)])
                        report(error)
                    }
                }
                enqueuePending(source)
            case .didFetchChanges:
                enqueuePending(source)
                changed()
            case .didSendChanges:
                changed()
            default: break
            }
        } catch {
            journal.context.rollback()
            report(error)
        }
    }

    nonisolated func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        await makeBatch(context, engine: syncEngine)
    }

    private func makeBatch(_ context: CKSyncEngine.SendChangesContext, engine source: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard !stopped, engine === source, !importFailed else { return nil }
        var changes: [CKSyncEngine.PendingRecordZoneChange] = []
        var bytes = 0
        for change in source.state.pendingRecordZoneChanges where context.options.scope.contains(change) {
            var estimate = 0
            if case .saveRecord(let id) = change, let document = try? journal.document(id.recordName) {
                estimate = document.fields.values.reduce(0) { total, field in
                    if case .binary(_, let count) = field.value { return total + count }
                    return total
                }
            }
            if !changes.isEmpty && (changes.count >= 10 || bytes + estimate > 8 * 1_024 * 1_024) { break }
            changes.append(change); bytes += estimate
        }
        guard !changes.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { [weak self] recordID in
            guard let self else { return nil }
            return await self.makeRecord(recordID, engine: source)
        }
    }

    private func makeRecord(_ recordID: CKRecord.ID, engine source: CKSyncEngine) -> CKRecord? {
        guard !stopped, engine === source, recordID.zoneID == zoneID else { return nil }
        do {
            let directory = assetRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
            guard let record = try journal.record(recordID.recordName, zone: zoneID, directory: directory) else { return nil }
            let key = recordID.recordName + ":" + (record["generation"] as? String ?? "")
            prepared[key] = directory
            return record
        } catch {
            blockedRecords.insert(recordID.recordName)
            source.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
            report(error)
            return nil
        }
    }

    private func clearAssets(_ record: CKRecord) {
        let key = record.recordID.recordName + ":" + (record["generation"] as? String ?? "")
        if let path = prepared.removeValue(forKey: key) { try? FileManager.default.removeItem(at: path) }
    }
}
