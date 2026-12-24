import XCTest
import AppKit
import CoreData
import CloudKit
@testable import ClipDeck

@MainActor final class SyncJournalTests: XCTestCase {
    private func stack(legacy: Bool = false, url: URL? = nil) throws -> NSPersistentContainer {
        let container = NSPersistentContainer(name: "Test", managedObjectModel: ClipStore.model(includeSyncMetadata: !legacy))
        let description = url.map { NSPersistentStoreDescription(url: $0) } ?? NSPersistentStoreDescription()
        if url == nil { description.type = NSInMemoryStoreType }
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]
        var failure: Error?
        container.loadPersistentStores { _, error in failure = error }
        if let failure { throw failure }
        return container
    }
    private func capture(_ text: String) -> PastePayload {
        PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]])
    }
    private func insert(_ context: NSManagedObjectContext, text: String = "original") throws -> NSManagedObject {
        let object = NSEntityDescription.insertNewObject(forEntityName: "StoredClip", into: context)
        let payload = capture(text)
        object.setValuesForKeys(["id": UUID().uuidString, "text": text, "fingerprint": payload.fingerprint,
                                "payload": try JSONEncoder().encode(payload), "createdAt": Date.now, "lastCopiedAt": Date.now])
        return object
    }

    func testUserDataAndOutboxRollbackTogether() throws {
        let container = try stack(), journal = try CloudSyncJournal(context: container.viewContext)
        let object = try insert(container.viewContext)
        let id = try XCTUnwrap(object.value(forKey: "id") as? String)
        try journal.prepareUserChanges()
        XCTAssertEqual(try journal.pendingKeys(), [SyncDocument.key(entity: "StoredClip", id: id)])
        container.viewContext.rollback()
        XCTAssertTrue(try journal.pendingKeys().isEmpty)
        XCTAssertNil(try journal.object(entity: "StoredClip", id: id))
    }

    func testOldUploadAcknowledgementCannotClearNewEdit() throws {
        let container = try stack(), journal = try CloudSyncJournal(context: container.viewContext)
        let object = try insert(container.viewContext)
        let key = SyncDocument.key(entity: "StoredClip", id: object.value(forKey: "id") as! String)
        try journal.prepareUserChanges(); try container.viewContext.save()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let record = try XCTUnwrap(journal.record(key, zone: CKRecordZone.ID(zoneName: "test", ownerName: CKCurrentUserDefaultName), directory: directory))
        object.setValue("edited while sending", forKey: "label")
        try journal.prepareUserChanges(); try container.viewContext.save()
        try journal.acknowledge(record)
        XCTAssertEqual(try journal.pendingKeys(), [key])
        XCTAssertEqual(try journal.document(key)?.fields["label"]?.value, .text("edited while sending"))
    }

    func testLegacyImportPreservesNewLocalEditsAndPendingDeletes() throws {
        let container = try stack(), journal = try CloudSyncJournal(context: container.viewContext)
        let object = try insert(container.viewContext)
        try container.viewContext.save(); try journal.seedUntrackedRecords()
        let id = object.value(forKey: "id") as! String
        let original = object.dictionaryWithValues(forKeys: Array(object.entity.attributesByName.keys))
        object.setValue("new local label", forKey: "label")
        try journal.prepareUserChanges(); try container.viewContext.save()
        var remote = original; remote["label"] = "stale remote label"; remote["pinned"] = true
        try journal.importLegacy([LegacyCloudMigration.Record(entity: "StoredClip", id: id, values: remote)], initialKeys: [SyncDocument.key(entity: "StoredClip", id: id)])
        XCTAssertEqual(object.value(forKey: "label") as? String, "new local label")
        XCTAssertEqual(object.value(forKey: "pinned") as? Bool, true)
        container.viewContext.delete(object); try journal.prepareUserChanges(); try container.viewContext.save()
        try journal.importLegacy([LegacyCloudMigration.Record(entity: "StoredClip", id: id, values: remote)], initialKeys: [])
        XCTAssertNil(try journal.object(entity: "StoredClip", id: id))
    }

    func testEraseDuringLegacyMigrationDoesNotBringUnknownHistoryBack() throws {
        let container = try stack(), journal = try CloudSyncJournal(context: container.viewContext)
        let id = UUID().uuidString
        try journal.setControl("privacyEraseAt", JSONEncoder().encode(Date.now)); try container.viewContext.save()
        try journal.importLegacy([LegacyCloudMigration.Record(entity: "StoredClip", id: id, values: ["id": id, "text": "old hidden history"])], initialKeys: [])
        XCTAssertNil(try journal.object(entity: "StoredClip", id: id))
        XCTAssertTrue(try XCTUnwrap(journal.document(SyncDocument.key(entity: "StoredClip", id: id))).deleted)
    }

    func testAccountSwitchCannotReuseAnExistingLibraryForUpload() throws {
        let container = try stack(), journal = try CloudSyncJournal(context: container.viewContext)
        try journal.bindAccount("account-A")
        try journal.bindAccount("account-A")
        XCTAssertThrowsError(try journal.bindAccount("account-B"))
        XCTAssertEqual(try journal.control("accountOwner"), Data("account-A".utf8))
    }

    func testLegacySnapshotRetainsExternalDataBeforeOrdinaryModelUpgrade() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = try stack(legacy: true, url: folder.appendingPathComponent("Clips.sqlite"))
        let text = String(repeating: "large original 原样 ", count: 20_000)
        let object = try insert(old.viewContext, text: text)
        let id = object.value(forKey: "id") as! String
        try old.viewContext.save()
        for store in old.persistentStoreCoordinator.persistentStores { try old.persistentStoreCoordinator.remove(store) }
        let migration = LegacyCloudMigration(root: folder)
        let manifest = try migration.prepare()
        XCTAssertEqual(manifest.initialKeys, [SyncDocument.key(entity: "StoredClip", id: id)])
        let snapshot = try stack(legacy: true, url: migration.snapshotURL)
        let copy = try XCTUnwrap(snapshot.viewContext.fetch(NSFetchRequest<NSManagedObject>(entityName: "StoredClip")).first)
        let bytes = try XCTUnwrap(copy.value(forKey: "payload") as? Data)
        XCTAssertEqual(try JSONDecoder().decode(PastePayload.self, from: bytes), capture(text))
        for store in snapshot.persistentStoreCoordinator.persistentStores { try snapshot.persistentStoreCoordinator.remove(store) }
        let upgraded = ClipStore(directory: folder)
        for _ in 0..<200 where !upgraded.ready && upgraded.errorMessage == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(upgraded.ready, upgraded.errorMessage ?? "")
        let clip = try XCTUnwrap(upgraded.clips.first)
        XCTAssertEqual(upgraded.payload(for: clip), capture(text))
        try upgraded.close()
    }
}
