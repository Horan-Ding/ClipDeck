import CloudKit
import Foundation

/// Offline service checks. Run only on the designated remote build machine.
/// Does not create a CKContainer, access real app storage or read clipboard.
@main
struct MobileLibrarySmoke {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("xiaotie-library-check-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ name: String) throws {
            guard try condition() else { throw NSError(domain: "MobileLibrarySmoke", code: checks + 1, userInfo: [NSLocalizedDescriptionKey: name]) }
            checks += 1
        }
        var snapshot = try MobileLibraryStore.read(directory: directory)
        try check(snapshot.cards == DemoSnippet.all, "missing library should expose explicit initial demo set")
        let local = DemoSnippet(id: "local-check", title: "本机测试", subtitle: "fixed fixture", symbol: "text.alignleft",
                                tone: .mint, text: "Local validation only", origin: .local, updatedAt: Date(timeIntervalSince1970: 100))
        try MobileLibraryStore.upsert(local, in: &snapshot)
        try MobileLibraryStore.save(snapshot, directory: directory)
        let loaded = try MobileLibraryStore.read(directory: directory)
        try check(loaded.cards.first == local, "saved card round trip")
        let edited = DemoSnippet(id: local.id, title: "编辑测试", subtitle: local.subtitle, symbol: local.symbol,
                                 tone: local.tone, text: "Edited fixed fixture", origin: .local, updatedAt: Date(timeIntervalSince1970: 110))
        try MobileLibraryStore.upsert(edited, in: &snapshot)
        try check(snapshot.cards.filter { $0.id == local.id }.count == 1 && snapshot.cards.first == edited, "editing must replace a stable ID")
        MobileLibraryStore.remove(ids: Set(snapshot.cards.map(\.id)), from: &snapshot)
        try MobileLibraryStore.save(snapshot, directory: directory)
        try check(try MobileLibraryStore.read(directory: directory).cards.isEmpty, "explicit clear must stay empty")

        let cloud = DemoSnippet(id: "cloud:StoredClip:11111111-1111-1111-1111-111111111111", title: "云端测试", subtitle: "fixed fixture",
                                symbol: "text.alignleft", tone: .mint, text: "Cloud fixture only", origin: .cloud,
                                updatedAt: Date(timeIntervalSince1970: 120))
        snapshot.cards = [local, cloud]
        let emptyPull = MobileCloudPull(cards: [], removedIDs: [], token: nil, accountHash: "fixed-test-hash", identity: "fixed-test-zone", skipped: 0)
        let noDeletion = emptyPull.applying(to: snapshot)
        try check(Set(noDeletion.cards.map(\.id)) == Set([local.id, cloud.id]), "empty cloud result must not infer deletion")
        let deletionPull = MobileCloudPull(cards: [], removedIDs: [cloud.id], token: nil, accountHash: "fixed-test-hash", identity: "fixed-test-zone", skipped: 0)
        let deleted = deletionPull.applying(to: snapshot)
        try check(deleted.cards == [local], "server deletion should remove only its downloaded card")

        let file = directory.appendingPathComponent("library-v1.json")
        let before = try Data(contentsOf: file)
        let invalid = DemoSnippet(id: "invalid", title: "无效测试", subtitle: "", symbol: "text.alignleft", tone: .mint,
                                  text: String(repeating: "x", count: MobileLibraryStore.maximumTextLength + 1), origin: .local)
        var rejected = false
        do { try MobileLibraryStore.upsert(invalid, in: &snapshot) } catch { rejected = true }
        try check(rejected, "oversized cards must be rejected")
        try check(try Data(contentsOf: file) == before, "invalid edit must not overwrite saved data")

        // Use the actual Mac codec source, not a hand-authored approximation of
        // its enum Codable representation or CloudKit asset field structure.
        let cloudID = "22222222-2222-2222-2222-222222222222"
        var macDocument = SyncDocument(entity: "StoredClip", id: cloudID)
        macDocument.fields = [
            "id": SyncField(value: .text(cloudID), version: .legacy),
            "kind": SyncField(value: .text("text"), version: .legacy),
            "text": SyncField(value: .text("Mac codec fixed fixture\n第二行"), version: .legacy),
            "label": SyncField(value: .text("Mac 编码验证"), version: .legacy),
            "lastCopiedAt": SyncField(value: .date(Date(timeIntervalSince1970: 200)), version: .legacy)
        ]
        let zone = CKRecordZone.ID(zoneName: "OfflineValidationOnly", ownerName: CKCurrentUserDefaultName)
        let assetDirectory = directory.appendingPathComponent("assets", isDirectory: true)
        let macRecord = try SyncRecordCodec.make(document: macDocument, binary: [:], zone: zone,
                                                 systemFields: nil, directory: assetDirectory)
        let compatible = try MobileCloudReader.decode(macRecord)
        if case .card(let card) = compatible {
            try check(card.text == "Mac codec fixed fixture\n第二行" && card.origin == .cloud && card.updatedAt == Date(timeIntervalSince1970: 200),
                      "mobile decoder must read actual Mac SyncDocument asset")
        } else { try check(false, "Mac text must become a mobile card") }

        snapshot.cloudToken = Data("opaque-offline-progress-token".utf8)
        try MobileLibraryStore.save(snapshot, directory: directory)
        let protectedBytes = try Data(contentsOf: file)
        macRecord["generation"] = "incorrect-checksum" as CKRecordValue
        rejected = false
        do { _ = try MobileCloudReader.decode(macRecord) } catch { rejected = true }
        try check(rejected, "bad cloud checksum must be rejected")
        let afterBadChecksum = try MobileLibraryStore.read(directory: directory)
        let afterBadChecksumBytes = try Data(contentsOf: file)
        try check(afterBadChecksum.cloudToken == snapshot.cloudToken && afterBadChecksumBytes == protectedBytes,
                  "bad cloud checksum must preserve local records and progress token")

        macDocument.format = 99
        let unsupportedRecord = try SyncRecordCodec.make(document: macDocument, binary: [:], zone: zone,
                                                         systemFields: nil, directory: assetDirectory)
        rejected = false
        do { _ = try MobileCloudReader.decode(unsupportedRecord) } catch { rejected = true }
        try check(rejected, "unknown Mac document format must be rejected")
        let afterBadSchema = try MobileLibraryStore.read(directory: directory)
        let afterBadSchemaBytes = try Data(contentsOf: file)
        try check(afterBadSchema.cloudToken == snapshot.cloudToken && afterBadSchemaBytes == protectedBytes,
                  "unknown cloud schema must preserve local records and progress token")

        let corrupt = Data("not valid JSON".utf8)
        try corrupt.write(to: file)
        rejected = false
        do { _ = try MobileLibraryStore.read(directory: directory) } catch { rejected = true }
        try check(rejected, "corrupt existing data must be reported")
        try check(try Data(contentsOf: file) == corrupt, "reading corrupt data must preserve bytes")
        print("Mobile library offline checks passed: \(checks)")
    }
}
