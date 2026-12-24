import AppKit
import CoreData
import XCTest
@testable import ClipDeck

@MainActor final class CloudIdentityMigrationTests: XCTestCase {
    private let dev = CloudSyncIdentity(container: "iCloud.dev.clipdeck.local", environment: .development, zone: "XiaotieSync-v2")
    private var prod: CloudSyncIdentity { CloudSyncIdentity(container: dev.container, environment: .production, zone: dev.zone) }
    private var roots: [URL] = []
    private var containers: [NSPersistentContainer] = []
    override func tearDown() {
        for container in containers {
            container.viewContext.reset()
            for store in container.persistentStoreCoordinator.persistentStores { try? container.persistentStoreCoordinator.remove(store) }
        }
        containers.removeAll()
        roots.forEach { try? FileManager.default.removeItem(at: $0) }; roots.removeAll()
        super.tearDown()
    }
    private func open(_ root: URL) throws -> (NSPersistentContainer, CloudSyncJournal) {
        let container = NSPersistentContainer(name: "ScopeTest", managedObjectModel: ClipStore.model())
        let description = NSPersistentStoreDescription(url: root.appendingPathComponent("Clips.sqlite"))
        description.shouldAddStoreAsynchronously = false
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        container.persistentStoreDescriptions = [description]
        var failure: Error?
        container.loadPersistentStores { _, error in failure = error }
        if let failure { throw failure }
        containers.append(container)
        return (container, try CloudSyncJournal(context: container.viewContext))
    }
    private func fixture() throws -> (URL, NSPersistentContainer, CloudSyncJournal) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        roots.append(root)
        let (container, journal) = try open(root)
        let context = container.viewContext
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 400,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let pixels = try XCTUnwrap(bitmap.bitmapData)
        var seed: UInt32 = 54321
        for index in 0..<bitmap.bytesPerRow * bitmap.pixelsHigh { seed = seed &* 1664525 &+ 1013904223; pixels[index] = UInt8(truncatingIfNeeded: seed >> 24) }
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let payload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]])
        let object = NSEntityDescription.insertNewObject(forEntityName: "StoredClip", into: context)
        object.setValuesForKeys(["id": UUID().uuidString, "fingerprint": payload.fingerprint, "kind": "image", "text": "",
            "payload": try JSONEncoder().encode(payload), "thumbnail": png, "byteCount": payload.byteCount, "imageWidth": 400,
            "imageHeight": 400, "createdAt": Date(timeIntervalSince1970: 10), "lastCopiedAt": Date(timeIntervalSince1970: 20),
            "pinned": true, "sourceName": "Source", "sourceBundleID": "test", "label": "保留图片"])
        try context.save(); try journal.seedUntrackedRecords()
        for item in try context.fetch(NSFetchRequest<NSManagedObject>(entityName: "SyncMetadata")) {
            item.setValue(Data("development-system-fields".utf8), forKey: "systemFields"); item.setValue(false, forKey: "pending")
        }
        var deleted = SyncDocument(entity: "StoredClip", id: UUID().uuidString)
        deleted.markDeleted(actor: "development-actor")
        try journal.store(deleted, pending: false, serverFields: Data("deleted-server-fields".utf8))
        try journal.setControl("engineState:" + dev.zone, Data("development-cursor".utf8))
        try journal.setControl("zoneInitialized:" + dev.zone, Data([1]))
        try journal.setControl("wakeupSubscription:" + dev.zone, Data([1]))
        try journal.setControl("accountOwner", Data("development-owner".utf8))
        try context.save()
        return (root, container, journal)
    }
    private func metadata(_ context: NSManagedObjectContext) throws -> [String: [String: Data]] {
        var result: [String: [String: Data]] = [:]
        for object in try context.fetch(NSFetchRequest<NSManagedObject>(entityName: "SyncMetadata")) {
            let id = try XCTUnwrap(object.value(forKey: "id") as? String)
            result[id] = ["document": object.value(forKey: "document") as? Data ?? Data(),
                          "systemFields": object.value(forKey: "systemFields") as? Data ?? Data(),
                          "pending": Data([(object.value(forKey: "pending") as? Bool ?? false) ? 1 : 0])]
        }
        return result
    }

    func testExistingDevelopmentClientAdoptsScopedCursorWithoutResending() throws {
        let (_, container, journal) = try fixture()
        let before = try metadata(container.viewContext)
        XCTAssertFalse(try journal.prepareIdentity(dev, legacy: nil) { _ in XCTFail("Development adoption does not need a migration backup") })
        XCTAssertEqual(try metadata(container.viewContext), before)
        XCTAssertEqual(try journal.control("engineState:" + dev.key), Data("development-cursor".utf8))
        XCTAssertEqual(try journal.control("accountOwner"), Data("development-owner".utf8))
    }

    func testProductionTransitionKeepsRecordsVersionsAndTombstonesAndBacksUpExternalAssets() throws {
        let (root, container, journal) = try fixture()
        _ = try journal.prepareIdentity(dev, legacy: nil) { _ in XCTFail() }
        let before = try LibraryArchive.capture(container.viewContext, defaults: .standard)
        let documents = try metadata(container.viewContext).mapValues { $0["document"]! }
        var backup: URL?
        XCTAssertTrue(try journal.prepareIdentity(prod, legacy: nil) { prior in
            backup = try CloudIdentityBackup.create(coordinator: container.persistentStoreCoordinator, root: root, from: prior, to: prod)
        })
        XCTAssertEqual(try LibraryArchive.capture(container.viewContext, defaults: .standard).records, before.records)
        let after = try metadata(container.viewContext)
        XCTAssertEqual(after.mapValues { $0["document"]! }, documents)
        XCTAssertTrue(after.values.allSatisfy { $0["systemFields"] == Data() && $0["pending"] == Data([1]) })
        XCTAssertNil(try journal.control("accountOwner")); XCTAssertNil(try journal.control("engineState:" + dev.key))
        XCTAssertNil(try journal.control("engineState:" + dev.zone))
        XCTAssertEqual(try LibraryArchive.readLegacy(directory: XCTUnwrap(backup), defaults: .standard, immutableSnapshot: true).records, before.records)
        let (restored, restoredJournal) = try open(XCTUnwrap(backup))
        XCTAssertEqual(try LibraryArchive.read(from: XCTUnwrap(backup).appendingPathComponent("Restore.xiaotiebackup")).records, before.records)
        XCTAssertEqual(try LibraryArchive.capture(restored.viewContext, defaults: .standard).records, before.records)
        XCTAssertEqual(try restoredJournal.control("engineState:" + dev.key), Data("development-cursor".utf8))
        XCTAssertTrue(try metadata(restored.viewContext).values.contains { $0["systemFields"] != Data() })
    }

    func testUnknownLegacyAndOtherContainerAndReverseTransitionAreBlocked() throws {
        let (_, container, journal) = try fixture()
        let before = try metadata(container.viewContext)
        XCTAssertThrowsError(try journal.prepareIdentity(prod, legacy: nil) { _ in XCTFail() })
        XCTAssertEqual(try metadata(container.viewContext), before)
        _ = try journal.prepareIdentity(dev, legacy: nil) { _ in XCTFail() }
        let other = CloudSyncIdentity(container: "iCloud.other", environment: .production, zone: dev.zone)
        XCTAssertThrowsError(try journal.prepareIdentity(other, legacy: nil) { _ in XCTFail() })
        _ = try journal.prepareIdentity(prod, legacy: nil) { _ in }
        XCTAssertThrowsError(try journal.prepareIdentity(dev, legacy: nil) { _ in XCTFail() })
        let bound = try JSONDecoder().decode(CloudSyncIdentity.self, from: XCTUnwrap(journal.control(CloudSyncIdentity.controlKey)))
        XCTAssertEqual(bound, prod)
    }

    func testFailedBackupAndCommitLeaveTransportStateUntouched() throws {
        let (_, container, journal) = try fixture()
        _ = try journal.prepareIdentity(dev, legacy: nil) { _ in XCTFail() }
        let before = try metadata(container.viewContext)
        XCTAssertThrowsError(try journal.prepareIdentity(prod, legacy: nil) { _ in throw CocoaError(.fileWriteOutOfSpace) })
        XCTAssertEqual(try metadata(container.viewContext), before)
        XCTAssertThrowsError(try journal.prepareIdentity(prod, legacy: nil, backup: { _ in }, checkpoint: { throw CocoaError(.fileWriteOutOfSpace) }))
        XCTAssertEqual(try metadata(container.viewContext), before)
        let bound = try JSONDecoder().decode(CloudSyncIdentity.self, from: XCTUnwrap(journal.control(CloudSyncIdentity.controlKey)))
        XCTAssertEqual(bound, dev)
    }

    func testRepeatedProductionOpenDoesNotResetAcknowledgedDocuments() throws {
        let (_, container, journal) = try fixture()
        _ = try journal.prepareIdentity(prod, legacy: dev) { _ in }
        let object = try XCTUnwrap(container.viewContext.fetch(NSFetchRequest<NSManagedObject>(entityName: "SyncMetadata")).first)
        object.setValue(false, forKey: "pending"); object.setValue(Data("production-etag".utf8), forKey: "systemFields")
        try container.viewContext.save()
        let before = try metadata(container.viewContext)
        XCTAssertFalse(try journal.prepareIdentity(prod, legacy: dev) { _ in XCTFail() })
        XCTAssertEqual(try metadata(container.viewContext), before)
    }

    func testCloudConsentDoesNotCrossEnvironmentBoundary() throws {
        let suite = "CloudIdentityConsent." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(1, forKey: CloudSyncPreferences.consentKey)
        XCTAssertFalse(CloudSyncPreferences(defaults: defaults, identity: prod).enabled)
        XCTAssertTrue(CloudSyncPreferences(defaults: defaults, identity: dev).enabled)
        XCTAssertFalse(CloudSyncPreferences(defaults: defaults, identity: prod).enabled)
        CloudSyncPreferences(defaults: defaults, identity: prod).setEnabled(true)
        XCTAssertTrue(CloudSyncPreferences(defaults: defaults, identity: prod).enabled)
        XCTAssertFalse(CloudSyncPreferences(defaults: defaults, identity: dev).enabled)
        XCTAssertNotEqual(prod.key, dev.key)
        XCTAssertFalse(CloudSyncOptions.applicationDefaults(info: ["CloudKitEnvironment": "Production"]).migrateLegacy)
    }
}
