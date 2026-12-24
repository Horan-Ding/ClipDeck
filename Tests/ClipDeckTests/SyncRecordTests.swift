import XCTest
import CloudKit
import CoreData
@testable import ClipDeck

final class SyncRecordTests: XCTestCase {
    private func document(_ id: String = UUID().uuidString) -> SyncDocument {
        SyncDocument(entity: "StoredClip", id: id, fields: ["id": SyncField(value: .text(id), version: .legacy)])
    }

    func testConcurrentRenameAndPinMergeWithoutLosingEitherChange() throws {
        var left = document(), right = left
        left.clock = 1; right.clock = 1
        left.fields["label"] = SyncField(value: .text("renamed"), version: SyncVersion(counter: 1, actor: "A"))
        right.fields["pinned"] = SyncField(value: .flag(true), version: SyncVersion(counter: 1, actor: "B"))
        let a = try SyncDocument.merged(left, right), b = try SyncDocument.merged(right, left)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.fields["label"]?.value, .text("renamed"))
        XCTAssertEqual(a.fields["pinned"]?.value, .flag(true))
    }

    func testDeletionBeatsUnobservedOfflineEditButExplicitUndoCanRevive() throws {
        var deleted = document(), offline = deleted
        deleted.markDeleted(actor: "A")
        offline.clock = 100
        offline.fields["label"] = SyncField(value: .text("offline"), version: SyncVersion(counter: 100, actor: "B"))
        XCTAssertTrue(try SyncDocument.merged(offline, deleted).deleted)
        var undo = deleted
        undo.deleted = false; undo.clock += 1; undo.revivesDeletion = deleted.deletionVersion
        undo.fields["id"] = SyncField(value: .text(undo.id), version: SyncVersion(counter: undo.clock, actor: "A"))
        XCTAssertFalse(try SyncDocument.merged(undo, deleted).deleted)
        var deletedAgain = undo
        deletedAgain.markDeleted(actor: "C")
        XCTAssertTrue(try SyncDocument.merged(undo, deletedAgain).deleted)
        XCTAssertTrue(deleted.fields.isEmpty, "Tombstones must not retain old text or binary references")
    }

    func testPayloadAndFingerprintStayTogetherAndStaleOCRIsDiscarded() throws {
        var old = document(), edited = old
        old.fields["fingerprint"] = SyncField(value: .text("old"), version: .legacy)
        old.fields["payload"] = SyncField(value: .binary(sha256: "old-asset", count: 1), version: .legacy)
        old.fields["recognizedText"] = SyncField(value: .text("stale OCR"), version: SyncVersion(counter: 20, actor: "B"))
        edited.fields["fingerprint"] = SyncField(value: .text("new"), version: SyncVersion(counter: 1, actor: "A"))
        edited.fields["payload"] = SyncField(value: .binary(sha256: "new-asset", count: 2), version: SyncVersion(counter: 1, actor: "A"))
        edited.fields["recognizedText"] = SyncField(value: .text(""), version: SyncVersion(counter: 1, actor: "A"))
        let merged = try SyncDocument.merged(old, edited)
        XCTAssertEqual(merged.fields["payload"]?.value, .binary(sha256: "new-asset", count: 2))
        XCTAssertEqual(merged.fields["recognizedText"]?.value, .text(""))
    }

    func testEqualVersionTieBreakIsDeterministic() throws {
        var a = document(), b = a
        a.fields["label"] = SyncField(value: .text("A"), version: .legacy)
        b.fields["label"] = SyncField(value: .text("B"), version: .legacy)
        XCTAssertEqual(try SyncDocument.merged(a, b), try SyncDocument.merged(b, a))
    }

    func testSameContentManualEditAndNewestRecopyArePreserved() throws {
        var a = document(), b = a
        a.fields["fingerprint"] = SyncField(value: .text("same"), version: .legacy)
        b.fields["fingerprint"] = a.fields["fingerprint"]
        a.fields["manual"] = SyncField(value: .flag(false), version: .legacy)
        b.fields["manual"] = SyncField(value: .flag(true), version: SyncVersion(counter: 1, actor: "B"))
        a.fields["lastCopiedAt"] = SyncField(value: .date(Date(timeIntervalSince1970: 100)), version: SyncVersion(counter: 2, actor: "Z"))
        b.fields["lastCopiedAt"] = SyncField(value: .date(Date(timeIntervalSince1970: 200)), version: SyncVersion(counter: 2, actor: "A"))
        let merged = try SyncDocument.merged(a, b)
        XCTAssertEqual(merged.fields["manual"]?.value, .flag(true))
        XCTAssertEqual(merged.fields["lastCopiedAt"]?.value, .date(Date(timeIntervalSince1970: 200)))
    }

    func testAssetsKeepOriginalBytesAndRejectMissingOrCorruptedData() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let payload = Data(repeating: 0x5a, count: 2 * 1_024 * 1_024)
        var document = document()
        document.fields["payload"] = SyncField(value: .binary(sha256: payload.syncDigest, count: payload.count), version: .legacy)
        let zone = CKRecordZone.ID(zoneName: "test", ownerName: CKCurrentUserDefaultName)
        let record = try SyncRecordCodec.make(document: document, binary: ["payload": payload], zone: zone, systemFields: nil, directory: directory)
        let (decoded, binary) = try SyncRecordCodec.decode(record)
        XCTAssertEqual(decoded, document); XCTAssertEqual(binary["payload"], payload)
        XCTAssertLessThan(try document.encoded().count, 2048, "Binary data must not be nested base64 in metadata")
        let file = try XCTUnwrap((record["blob_payload"] as? CKAsset)?.fileURL)
        try Data([0x01]).write(to: file)
        XCTAssertThrowsError(try SyncRecordCodec.decode(record))
        record["blob_payload"] = nil
        XCTAssertThrowsError(try SyncRecordCodec.decode(record))
    }

    func testTombstoneExplicitlyClearsPreviouslyUploadedAssets() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var document = document()
        let zone = CKRecordZone.ID(zoneName: "test", ownerName: CKCurrentUserDefaultName)
        let old = CKRecord(recordType: SyncRecordCodec.recordType, recordID: CKRecord.ID(recordName: document.key, zoneID: zone))
        document.markDeleted(actor: "A")
        let record = try SyncRecordCodec.make(document: document, binary: [:], zone: zone, systemFields: SyncRecordCodec.systemFields(old), directory: directory)
        XCTAssertNil(record["blob_payload"])
        XCTAssertTrue(record.changedKeys().contains("blob_payload"))
    }
}
