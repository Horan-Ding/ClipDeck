// Remote-only, offline validation. The source database is copied read-only and never opened as a ClipStore.
import AppKit
import CoreData

@main struct ProductionCloneValidation {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 4 else { throw CloudIdentityError.backupFailed }
        let source = URL(fileURLWithPath: args[1], isDirectory: true)
        let root = URL(fileURLWithPath: args[2], isDirectory: true)
        let output = URL(fileURLWithPath: args[3])
        guard source.standardizedFileURL != root.standardizedFileURL, !FileManager.default.fileExists(atPath: root.path) else { throw CloudIdentityError.backupFailed }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let model = ClipStore.model()
        let copy = NSPersistentStoreCoordinator(managedObjectModel: model)
        try copy.replacePersistentStore(at: root.appendingPathComponent("Clips.sqlite"), destinationOptions: nil,
            withPersistentStoreFrom: source.appendingPathComponent("Clips.sqlite"), sourceOptions: [NSReadOnlyPersistentStoreOption: true], ofType: NSSQLiteStoreType)
        let container = NSPersistentContainer(name: "ProductionClone", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: root.appendingPathComponent("Clips.sqlite"))
        description.shouldAddStoreAsynchronously = false
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        container.persistentStoreDescriptions = [description]
        var failure: Error?
        container.loadPersistentStores { _, error in failure = error }
        if let failure { throw failure }
        defer {
            container.viewContext.reset()
            for store in container.persistentStoreCoordinator.persistentStores { try? container.persistentStoreCoordinator.remove(store) }
        }
        let journal = try CloudSyncJournal(context: container.viewContext)
        let defaults = UserDefaults(suiteName: "dev.clipdeck.local")!
        let before = try LibraryArchive.capture(container.viewContext, defaults: defaults)
        func metadata() throws -> [String: (Data, Bool, Bool)] {
            var result: [String: (Data, Bool, Bool)] = [:]
            for object in try container.viewContext.fetch(NSFetchRequest<NSManagedObject>(entityName: "SyncMetadata")) {
                guard let id = object.value(forKey: "id") as? String, let document = object.value(forKey: "document") as? Data else { throw SyncDataError.invalidDocument }
                result[id] = (document, object.value(forKey: "systemFields") != nil, object.value(forKey: "pending") as? Bool ?? false)
            }
            return result
        }
        let oldMetadata = try metadata()
        let dev = CloudSyncIdentity(container: "iCloud.dev.clipdeck.local", environment: .development, zone: "XiaotieSync-v2")
        let prod = CloudSyncIdentity(container: dev.container, environment: .production, zone: dev.zone)
        var backup: URL?
        _ = try journal.prepareIdentity(prod, legacy: dev) { prior in
            backup = try CloudIdentityBackup.create(coordinator: container.persistentStoreCoordinator, root: root, from: prior, to: prod, defaults: defaults)
        }
        let after = try LibraryArchive.capture(container.viewContext, defaults: defaults)
        let newMetadata = try metadata()
        let versionsMatch = Set(oldMetadata.keys) == Set(newMetadata.keys) && oldMetadata.allSatisfy { newMetadata[$0.key]?.0 == $0.value.0 }
        guard let backup else { throw CloudIdentityError.backupFailed }
        let recovery = try LibraryArchive.read(from: backup.appendingPathComponent("Restore.xiaotiebackup"))
        let valid = before.records == after.records && recovery.records == before.records && versionsMatch && newMetadata.values.allSatisfy { !$0.1 && $0.2 }
        let report: [String: Any] = ["completed": valid, "sourceReadOnly": true, "cloudAccessed": false,
            "clips": before.clipCount, "images": before.imageCount, "boards": before.boardCount,
            "allRecordsPreserved": before.records == after.records, "allVersionsAndTombstonesPreserved": versionsMatch,
            "serverFieldsBefore": oldMetadata.values.filter { $0.1 }.count, "serverFieldsAfter": newMetadata.values.filter { $0.1 }.count,
            "allDocumentsPending": newMetadata.values.allSatisfy { $0.2 }, "backupRestoreMatches": recovery.records == before.records,
            "recordsDigest": try after.recordsDigest()]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output, options: .atomic)
        print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
        guard valid else { throw SyncDataError.invalidDocument }
    }
}
