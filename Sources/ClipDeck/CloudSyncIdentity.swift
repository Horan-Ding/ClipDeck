import Foundation
import CoreData

enum CloudEnvironment: String, Codable {
    case development = "Development", production = "Production"
}

struct CloudSyncIdentity: Codable, Equatable {
    var container: String
    var environment: CloudEnvironment
    var zone: String
    var key: String { Data((container + "\n" + environment.rawValue + "\n" + zone).utf8).syncDigest }
    var consentKey: String { container + "/" + environment.rawValue }
    static let controlKey = "cloudIdentity.v1"

    static func application(info: [String: Any]? = Bundle.main.infoDictionary, zone: String? = nil) -> Self? {
        guard let container = info?["CloudKitContainerIdentifier"] as? String, CloudSyncPreferences.isConfigured(container),
              let environment = CloudEnvironment(rawValue: info?["CloudKitEnvironment"] as? String ?? "Development") else { return nil }
        return Self(container: container, environment: environment, zone: zone ?? CloudSyncOptions.applicationDefaults(info: info).zoneName)
    }
    static func legacy(info: [String: Any]? = Bundle.main.infoDictionary) -> Self? {
        guard let container = info?["LegacyCloudKitContainerIdentifier"] as? String,
              CloudSyncPreferences.isConfigured(container), let zone = info?["LegacyCloudKitZone"] as? String, !zone.isEmpty else { return nil }
        return Self(container: container, environment: .development, zone: zone)
    }
}

enum CloudIdentityError: LocalizedError {
    case unknownLegacy, unsupportedTransition, backupFailed
    var errorDescription: String? {
        switch self {
        case .unknownLegacy: L10n.tr("无法确认旧同步状态的来源，已停止同步。请先导出备份再迁移。")
        case .unsupportedTransition: L10n.tr("当前资料库属于另一同步环境，已停止同步并保留原资料。请使用备份导入或恢复对应版本。")
        case .backupFailed: L10n.tr("无法完成同步环境切换前的备份，原资料与同步状态保持保留。")
        }
    }
}

@MainActor enum CloudIdentityBackup {
    static func create(coordinator: NSPersistentStoreCoordinator, root: URL, from: CloudSyncIdentity?, to: CloudSyncIdentity, defaults: UserDefaults = .standard) throws -> URL {
        guard let source = coordinator.persistentStores.first?.url else { throw CloudIdentityError.backupFailed }
        let directory = root.appendingPathComponent("CloudEnvironmentBackups", isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let writer = NSPersistentStoreCoordinator(managedObjectModel: coordinator.managedObjectModel)
        try writer.replacePersistentStore(at: directory.appendingPathComponent("Clips.sqlite"), destinationOptions: nil,
            withPersistentStoreFrom: source, sourceOptions: [NSReadOnlyPersistentStoreOption: true], ofType: NSSQLiteStoreType)
        try LibraryArchive.readLegacy(directory: directory, defaults: defaults, immutableSnapshot: true).write(to: directory.appendingPathComponent("Restore.xiaotiebackup"))
        struct Manifest: Codable { var from: CloudSyncIdentity?; var to: CloudSyncIdentity; var createdAt: Date }
        try JSONEncoder().encode(Manifest(from: from, to: to, createdAt: .now)).write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
        return directory
    }
}

extension CloudSyncJournal {
    /// Changes only transport state. Live values, field versions and tombstones stay intact.
    @discardableResult func prepareIdentity(_ requested: CloudSyncIdentity, legacy: CloudSyncIdentity?,
        backup: (CloudSyncIdentity?) throws -> Void, checkpoint: (() throws -> Void)? = nil) throws -> Bool {
        let saved = try control(CloudSyncIdentity.controlKey).map { try JSONDecoder().decode(CloudSyncIdentity.self, from: $0) }
        if saved == requested { return false }
        let metadata = try context.fetch(NSFetchRequest<NSManagedObject>(entityName: "SyncMetadata"))
        let controls = try context.fetch(NSFetchRequest<NSManagedObject>(entityName: "SyncControl"))
        let oldTransport = metadata.contains { $0.value(forKey: "systemFields") != nil } || controls.contains {
            let key = $0.value(forKey: "id") as? String ?? ""
            return key.hasPrefix("engineState:") || key.hasPrefix("zoneInitialized:") || key == "accountOwner"
        }
        var prior = saved
        if prior == nil && oldTransport {
            if requested.environment == .development { prior = requested }
            else {
                guard let legacy else { throw CloudIdentityError.unknownLegacy }
                prior = legacy
            }
        }
        if let prior, prior != requested {
            guard prior.container == requested.container, prior.environment == .development, requested.environment == .production else {
                throw CloudIdentityError.unsupportedTransition
            }
        }
        let changing = prior != nil && prior != requested
        let hasRecords = try ["StoredClip", "StoredBoard"].contains { entity in
            try context.count(for: NSFetchRequest<NSFetchRequestResult>(entityName: entity)) > 0
        }
        if changing || (saved == nil && requested.environment == .production && hasRecords) {
            do { try backup(prior) } catch { throw CloudIdentityError.backupFailed }
        }
        do {
            if changing || (saved == nil && requested.environment == .production) {
                for object in metadata {
                    object.setValue(nil, forKey: "systemFields")
                    object.setValue(true, forKey: "pending")
                }
                for object in controls {
                    let key = object.value(forKey: "id") as? String ?? ""
                    if ["engineState:", "zoneInitialized:", "wakeupSubscription:"].contains(where: key.hasPrefix) || key == "accountOwner" {
                        context.delete(object)
                    }
                }
            } else if saved == nil {
                // Existing 0.7 Development clients retain their cursor and acknowledgment state.
                for prefix in ["engineState:", "zoneInitialized:", "wakeupSubscription:"] {
                    if let old = try control(prefix + requested.zone) { try setControl(prefix + requested.key, old) }
                }
            }
            try setControl(CloudSyncIdentity.controlKey, JSONEncoder().encode(requested))
            try checkpoint?()
            try context.save()
            return changing
        } catch { context.rollback(); throw error }
    }
}
