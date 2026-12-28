import Foundation
import CoreData
import CloudKit

/// The outbox, conflict versions and received records commit in the same SQLite transaction.
@MainActor final class CloudSyncJournal {
    let context: NSManagedObjectContext
    let actorID: String

    init(context: NSManagedObjectContext) throws {
        self.context = context
        let key = "deviceActor"
        let request = NSFetchRequest<NSManagedObject>(entityName: "SyncControl")
        request.predicate = NSPredicate(format: "id == %@", key)
        if let data = try context.fetch(request).first?.value(forKey: "value") as? Data,
           let value = String(data: data, encoding: .utf8) { actorID = value }
        else {
            actorID = UUID().uuidString
            let object = NSEntityDescription.insertNewObject(forEntityName: "SyncControl", into: context)
            object.setValue(key, forKey: "id"); object.setValue(Data(actorID.utf8), forKey: "value")
            try context.save()
        }
    }

    func control(_ key: String) throws -> Data? {
        let request = NSFetchRequest<NSManagedObject>(entityName: "SyncControl")
        request.predicate = NSPredicate(format: "id == %@", key)
        return try context.fetch(request).first?.value(forKey: "value") as? Data
    }
    func setControl(_ key: String, _ value: Data?) throws {
        let request = NSFetchRequest<NSManagedObject>(entityName: "SyncControl")
        request.predicate = NSPredicate(format: "id == %@", key)
        let object = try context.fetch(request).first ?? NSEntityDescription.insertNewObject(forEntityName: "SyncControl", into: context)
        object.setValue(key, forKey: "id"); object.setValue(value, forKey: "value")
    }
    func bindAccount(_ fingerprint: String) throws {
        if let previous = try control("accountOwner"), previous != Data(fingerprint.utf8) { throw SyncDataError.accountChanged }
        try setControl("accountOwner", Data(fingerprint.utf8)); try context.save()
    }

    func metadata(_ key: String, create: Bool = false) throws -> NSManagedObject? {
        let request = NSFetchRequest<NSManagedObject>(entityName: "SyncMetadata")
        request.predicate = NSPredicate(format: "id == %@", key)
        if let object = try context.fetch(request).first { return object }
        guard create else { return nil }
        let object = NSEntityDescription.insertNewObject(forEntityName: "SyncMetadata", into: context)
        object.setValue(key, forKey: "id")
        return object
    }
    func document(_ key: String) throws -> SyncDocument? {
        guard let data = try metadata(key)?.value(forKey: "document") as? Data else { return nil }
        return try JSONDecoder().decode(SyncDocument.self, from: data)
    }
    func object(entity: String, id: String) throws -> NSManagedObject? {
        let request = NSFetchRequest<NSManagedObject>(entityName: entity)
        request.predicate = NSPredicate(format: "id == %@", id)
        return try context.fetch(request).first
    }

    func store(_ document: SyncDocument, pending: Bool, serverFields: Data? = nil) throws {
        let meta = try metadata(document.key, create: true)!
        meta.setValue(try document.encoded(), forKey: "document")
        meta.setValue(pending, forKey: "pending")
        if let serverFields { meta.setValue(serverFields, forKey: "systemFields") }
    }

    func seedUntrackedRecords() throws {
        for entity in ["StoredClip", "StoredBoard"] {
            for object in try context.fetch(NSFetchRequest<NSManagedObject>(entityName: entity)) {
                guard let id = object.value(forKey: "id") as? String else { continue }
                let key = SyncDocument.key(entity: entity, id: id)
                guard try metadata(key) == nil else { continue }
                var document = SyncDocument(entity: entity, id: id)
                let attributes = object.entity.attributesByName
                try document.update(values: object.dictionaryWithValues(forKeys: Array(attributes.keys)), attributes: attributes,
                                    keys: Set(attributes.keys), actor: actorID, legacy: true)
                try store(document, pending: true)
            }
        }
        try context.save()
    }

    /// Call before saving the user context; rollback also rolls back the outbox on failure.
    func prepareUserChanges() throws {
        context.processPendingChanges()
        let changes = context.insertedObjects.union(context.updatedObjects).union(context.deletedObjects)
            .filter { ["StoredClip", "StoredBoard"].contains($0.entity.name ?? "") }
        for object in changes {
            guard let entity = object.entity.name, let id = object.value(forKey: "id") as? String else { continue }
            let key = SyncDocument.key(entity: entity, id: id)
            var document = try self.document(key) ?? SyncDocument(entity: entity, id: id)
            if object.isDeleted { document.markDeleted(actor: actorID) }
            else {
                let attributes = object.entity.attributesByName
                let keys = object.isInserted ? Set(attributes.keys) : Set(object.changedValues().keys).intersection(attributes.keys)
                guard !keys.isEmpty else { continue }
                try document.update(values: object.dictionaryWithValues(forKeys: Array(attributes.keys)), attributes: attributes,
                                    keys: keys, actor: actorID)
            }
            try store(document, pending: true)
        }
    }

    func pendingKeys() throws -> [String] {
        let request = NSFetchRequest<NSManagedObject>(entityName: "SyncMetadata")
        request.predicate = NSPredicate(format: "pending == YES")
        request.sortDescriptors = [NSSortDescriptor(key: "id", ascending: true)]
        return try context.fetch(request).compactMap { $0.value(forKey: "id") as? String }
    }
    func record(_ key: String, zone: CKRecordZone.ID, directory: URL) throws -> CKRecord? {
        guard let document = try document(key), let meta = try metadata(key) else { return nil }
        var binary: [String: Data] = [:]
        if !document.deleted {
            guard let object = try object(entity: document.entity, id: document.id) else { throw SyncDataError.invalidDocument }
            for (key, attribute) in object.entity.attributesByName where attribute.attributeType == .binaryDataAttributeType {
                if let value = object.value(forKey: key) as? Data { binary[key] = value }
            }
        }
        return try SyncRecordCodec.make(document: document, binary: binary, zone: zone,
                                        systemFields: meta.value(forKey: "systemFields") as? Data, directory: directory)
    }

    func acknowledge(_ record: CKRecord) throws {
        guard let meta = try metadata(record.recordID.recordName),
              let bytes = meta.value(forKey: "document") as? Data else { return }
        meta.setValue(SyncRecordCodec.systemFields(record), forKey: "systemFields")
        // An older response must not acknowledge an edit committed while its upload was in flight.
        if bytes.syncDigest == record["generation"] as? String { meta.setValue(false, forKey: "pending") }
        try context.save()
    }

    func apply(_ record: CKRecord) throws {
        let (remote, remoteBinary) = try SyncRecordCodec.decode(record)
        let local = try document(remote.key)
        if local == nil, let data = try control("privacyEraseAt"),
           let erasedAt = try? JSONDecoder().decode(Date.self, from: data),
           (record.creationDate ?? .distantPast) <= erasedAt {
            var tombstone = remote
            tombstone.markDeleted(actor: actorID)
            try store(tombstone, pending: true, serverFields: SyncRecordCodec.systemFields(record))
            try context.save()
            return
        }
        let merged = try local.map { try SyncDocument.merged($0, remote) } ?? remote
        let existing = try object(entity: merged.entity, id: merged.id)
        if merged.deleted {
            if let existing { context.delete(existing) }
        } else {
            let object = existing ?? NSEntityDescription.insertNewObject(forEntityName: merged.entity, into: context)
            for (key, field) in merged.fields {
                guard object.entity.attributesByName[key] != nil else { continue }
                if case .binary(let hash, let count) = field.value {
                    let data: Data?
                    if field == remote.fields[key] { data = remoteBinary[key] }
                    else { data = existing?.value(forKey: key) as? Data }
                    guard let data, data.count == count, data.syncDigest == hash else { throw SyncDataError.missingAsset(key) }
                    object.setValue(data, forKey: key)
                } else { object.setValue(field.value.scalar, forKey: key) }
            }
            object.setValue(merged.id, forKey: "id")
        }
        try store(merged, pending: merged != remote, serverFields: SyncRecordCodec.systemFields(record))
        try context.save()
    }

    func applyHardDeletion(_ key: String) throws {
        guard let identity = SyncDocument.identity(key) else { return }
        var document = try self.document(key) ?? SyncDocument(entity: identity.entity, id: identity.id)
        document.markDeleted(actor: actorID)
        if let object = try object(entity: identity.entity, id: identity.id) { context.delete(object) }
        try store(document, pending: true)
        try metadata(key)?.setValue(nil, forKey: "systemFields")
        try context.save()
    }

    /// Reconcile the drained v1 snapshot without overwriting edits made after the snapshot was taken.
    func importLegacy(_ records: [LegacyCloudMigration.Record], initialKeys: Set<String>) throws {
        let finalKeys = Set(records.map(\.key))
        let privacyErased = try control("privacyEraseAt") != nil
        for record in records {
            let legacyVersion = SyncVersion(counter: Int64(max(0, (record.modifiedAt?.timeIntervalSince1970 ?? 0) * 1_000_000)), actor: "legacy", generation: 0)
            let existingDocument = try self.document(record.key)
            var document = existingDocument ?? SyncDocument(entity: record.entity, id: record.id)
            if existingDocument == nil && privacyErased {
                document.markDeleted(actor: actorID)
                try store(document, pending: true)
                continue
            }
            if document.deleted { continue }
            let object = try object(entity: record.entity, id: record.id) ?? NSEntityDescription.insertNewObject(forEntityName: record.entity, into: context)
            let attributes = object.entity.attributesByName
            for (key, value) in record.values where attributes[key] != nil {
                let version = document.fields[key]?.version ?? .legacy
                if version.generation == 0 && version <= legacyVersion { object.setValue(value is NSNull ? nil : value, forKey: key) }
            }
            object.setValue(record.id, forKey: "id")
            let zeroKeys = Set(attributes.keys.filter { let version = document.fields[$0]?.version ?? .legacy; return version.generation == 0 && version <= legacyVersion })
            try document.update(values: object.dictionaryWithValues(forKeys: Array(attributes.keys)), attributes: attributes,
                                    keys: zeroKeys, actor: actorID, legacy: true, legacyVersion: legacyVersion)
            try store(document, pending: true)
        }
        for key in initialKeys.subtracting(finalKeys) {
            guard let identity = SyncDocument.identity(key) else { continue }
            var document = try self.document(key) ?? SyncDocument(entity: identity.entity, id: identity.id)
            if let object = try object(entity: identity.entity, id: identity.id) {
                if document.fields.values.contains(where: { $0.version.generation > 0 }) {
                    if identity.entity == "StoredBoard" { throw SyncDataError.legacyBoardConflict }
                    // Preserve concurrent local work as a separate item before honoring the old deletion.
                    let copy = NSEntityDescription.insertNewObject(forEntityName: identity.entity, into: context)
                    copy.setValuesForKeys(object.dictionaryWithValues(forKeys: Array(object.entity.attributesByName.keys)))
                    copy.setValue(UUID().uuidString, forKey: "id")
                    if identity.entity == "StoredClip" {
                        copy.setValue(true, forKey: "manual")
                        copy.setValue(String(((copy.value(forKey: "label") as? String ?? "") + L10n.tr("（迁移保留）")).prefix(120)), forKey: "label")
                    }
                }
                context.delete(object)
            }
            document.markDeleted(actor: "legacy-migration")
            try store(document, pending: true)
        }
        // Only freshly-created conflict copies need local versions; imported records already have metadata.
        for object in context.insertedObjects where ["StoredClip", "StoredBoard"].contains(object.entity.name ?? "") {
            let entity = object.entity.name!, id = object.value(forKey: "id") as! String
            let key = SyncDocument.key(entity: entity, id: id)
            if try metadata(key) == nil {
                var document = SyncDocument(entity: entity, id: id)
                let attributes = object.entity.attributesByName
                try document.update(values: object.dictionaryWithValues(forKeys: Array(attributes.keys)), attributes: attributes,
                                    keys: Set(attributes.keys), actor: actorID)
                try store(document, pending: true)
            }
        }
        try setControl("legacyImported", Data([1]))
        try context.save()
    }
}
