import Foundation
import CoreData
import CloudKit

/// A one-time v1 drain. It is closed before CKSyncEngine starts; v1 is never a second steady-state writer.
@MainActor final class LegacyCloudMigration {
    struct Manifest: Codable {
        var initialKeys: Set<String>
    }
    struct Record {
        var entity: String
        var id: String
        var values: [String: Any]
        var modifiedAt: Date? = nil
        var key: String { SyncDocument.key(entity: entity, id: id) }
    }
    let root: URL
    var snapshotURL: URL { root.appendingPathComponent(".legacy-cloud-v1/Clips.sqlite") }
    private var manifestURL: URL { root.appendingPathComponent(".legacy-cloud-v1-manifest.json") }

    init(root: URL) { self.root = root }

    /// Must run before upgrading the original store's model, even when cloud sync is disabled.
    func prepare() throws -> Manifest {
        if let data = try? Data(contentsOf: manifestURL) { return try JSONDecoder().decode(Manifest.self, from: data) }
        let source = root.appendingPathComponent("Clips.sqlite")
        let oldModel = ClipStore.model(includeSyncMetadata: false)
        let directory = snapshotURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var initial: Set<String> = []
        if FileManager.default.fileExists(atPath: source.path) {
            let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(ofType: NSSQLiteStoreType, at: source, options: nil)
            if oldModel.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) {
                let coordinator = NSPersistentStoreCoordinator(managedObjectModel: oldModel)
                try coordinator.replacePersistentStore(at: snapshotURL, destinationOptions: nil,
                                                       withPersistentStoreFrom: source, sourceOptions: [NSReadOnlyPersistentStoreOption: true],
                                                       ofType: NSSQLiteStoreType)
                let reader = NSPersistentContainer(name: "LegacySnapshot", managedObjectModel: oldModel)
                let description = NSPersistentStoreDescription(url: snapshotURL)
                description.shouldAddStoreAsynchronously = false
                reader.persistentStoreDescriptions = [description]
                var failure: Error?
                reader.loadPersistentStores { _, error in failure = error }
                if let failure { throw failure }
                initial = Set(try Self.records(reader.viewContext).map(\.key))
                for store in reader.persistentStoreCoordinator.persistentStores { try reader.persistentStoreCoordinator.remove(store) }
            }
        }
        let manifest = Manifest(initialKeys: initial)
        try JSONEncoder().encode(manifest).write(to: manifestURL, options: .atomic)
        return manifest
    }

    private static func records(_ context: NSManagedObjectContext, cloud: NSPersistentCloudKitContainer? = nil) throws -> [Record] {
        var result: [Record] = []
        for entity in ["StoredClip", "StoredBoard"] {
            for object in try context.fetch(NSFetchRequest<NSManagedObject>(entityName: entity)) {
                guard let id = object.value(forKey: "id") as? String, !id.isEmpty else { continue }
                result.append(Record(entity: entity, id: id, values: object.dictionaryWithValues(forKeys: Array(object.entity.attributesByName.keys)),
                                     modifiedAt: cloud?.record(for: object.objectID)?.modificationDate))
            }
        }
        return result
    }

    func drain(containerIdentifier: String, timeout: TimeInterval = 180, progress: @escaping (String) -> Void) async throws -> ([Record], Manifest) {
        let manifest = try prepare()
        let legacy = NSPersistentCloudKitContainer(name: "ClipDeck", managedObjectModel: ClipStore.model(includeSyncMetadata: false))
        let description = NSPersistentStoreDescription(url: snapshotURL)
        description.shouldMigrateStoreAutomatically = true
        description.shouldInferMappingModelAutomatically = true
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        let cloud = NSPersistentCloudKitContainerOptions(containerIdentifier: containerIdentifier)
        cloud.databaseScope = .private
        description.cloudKitContainerOptions = cloud
        legacy.persistentStoreDescriptions = [description]
        legacy.viewContext.automaticallyMergesChangesFromParent = true
        legacy.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        let monitor = DrainMonitor()
        let observer = NotificationCenter.default.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification, object: legacy, queue: .main) { notification in
            guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event else { return }
            Task { @MainActor in monitor.receive(event) }
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
            legacy.viewContext.reset()
            for store in legacy.persistentStoreCoordinator.persistentStores { try? legacy.persistentStoreCoordinator.remove(store) }
        }
        progress(L10n.tr("正在迁移旧版 iCloud 资料…本机记录仍可使用"))
        var opened = false, openingError: Error?
        legacy.loadPersistentStores { _, error in
            Task { @MainActor in opened = true; openingError = error }
        }
        let deadline = Date.now.addingTimeInterval(timeout)
        while Date.now < deadline {
            try Task.checkCancellation()
            if let openingError { throw openingError }
            if opened && monitor.imported && monitor.exported && monitor.active.isEmpty && Date.now.timeIntervalSince(monitor.lastEvent) > 2 {
                legacy.viewContext.refreshAllObjects()
                return (try Self.records(legacy.viewContext, cloud: legacy), manifest)
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw SyncDataError.legacyTimeout
    }

    func removeDrainedSnapshot() {
        // This is an internal migration copy, not the user's live store or upgrade backup.
        try? FileManager.default.removeItem(at: snapshotURL.deletingLastPathComponent())
    }

    @MainActor private final class DrainMonitor {
        var imported = false
        var exported = false
        var active: Set<UUID> = []
        var lastEvent = Date.now
        func receive(_ event: NSPersistentCloudKitContainer.Event) {
            lastEvent = .now
            if event.endDate == nil { active.insert(event.identifier) }
            else {
                active.remove(event.identifier)
                if event.succeeded {
                    if event.type == .import { imported = true }
                    if event.type == .export { exported = true }
                } else { imported = false; exported = false }
            }
        }
    }
}
