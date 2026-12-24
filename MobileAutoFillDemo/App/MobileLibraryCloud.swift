import CloudKit
import CryptoKit
import Foundation

enum MobileCloudError: LocalizedError {
    case notConfigured, accountUnavailable, accountChanged, configurationChanged, invalidRecord, batchTooLarge

    var errorDescription: String? {
        switch self {
        case .notConfigured: "此安装包尚未配置 iCloud 权限，当前使用手机本地记录。"
        case .accountUnavailable: "当前 iCloud 账户不可用，请在系统设置中检查登录状态。"
        case .accountChanged: "iCloud 账户已更换。原记录仍保留；请先清除本机下载副本，再连接新账户。"
        case .configurationChanged: "同步来源已变更。原记录仍保留；请先清除本机下载副本，再重新启用。"
        case .invalidRecord: "云端记录未通过完整性检查，本机记录和同步进度均已保留。"
        case .batchTooLarge: "本次同步资料超出手机演示版的容量限制，本机记录仍保留。"
        }
    }
}

struct MobileCloudPull {
    var cards: [DemoSnippet]
    var removedIDs: Set<String>
    var token: Data?
    var accountHash: String
    var identity: String
    var skipped: Int

    func applying(to snapshot: MobileLibraryStore.Snapshot) -> MobileLibraryStore.Snapshot {
        var result = snapshot
        result.cards.removeAll { $0.origin == .cloud && removedIDs.contains($0.id) }
        for card in cards {
            result.cards.removeAll { $0.id == card.id }
            result.cards.append(card)
        }
        result.cards.sort { a, b in a.updatedAt == b.updatedAt ? a.id < b.id : a.updatedAt > b.updatedAt }
        result.cards = Array(result.cards.prefix(MobileLibraryStore.maximumCards))
        result.cloudToken = token
        result.cloudAccountHash = accountHash
        result.cloudIdentity = identity
        result.cloudLastSuccess = Date()
        return result
    }
}

/// Containing-app-only read access. This type never saves a record, creates a
/// zone/subscription, or changes the Mac library. Keyboard/Shortcuts use cache.
enum MobileCloudReader {
    struct Configuration {
        let container: String
        let zone: String
        let environment: String
        var identity: String { container + "/" + environment + "/" + zone }
    }

    static var configuration: Configuration? {
        guard Bundle.main.object(forInfoDictionaryKey: "MobileCloudKitEnabled") as? Bool == true,
              let container = Bundle.main.object(forInfoDictionaryKey: "CloudKitContainerIdentifier") as? String,
              container.hasPrefix("iCloud.") else { return nil }
        return Configuration(container: container,
                             zone: Bundle.main.object(forInfoDictionaryKey: "MobileCloudKitZone") as? String ?? "XiaotieSync-v2",
                             environment: Bundle.main.object(forInfoDictionaryKey: "CloudKitEnvironment") as? String ?? "Development")
    }

    static func pull(snapshot: MobileLibraryStore.Snapshot) async throws -> MobileCloudPull {
        guard let config = configuration else { throw MobileCloudError.notConfigured }
        if let old = snapshot.cloudIdentity, old != config.identity { throw MobileCloudError.configurationChanged }
        let container = CKContainer(identifier: config.container)
        guard try await container.accountStatus() == .available else { throw MobileCloudError.accountUnavailable }
        let user = try await container.userRecordID()
        let account = digest(Data(user.recordName.utf8))
        if let old = snapshot.cloudAccountHash, old != account { throw MobileCloudError.accountChanged }
        let zone = CKRecordZone.ID(zoneName: config.zone, ownerName: CKCurrentUserDefaultName)
        let previous = try decodeToken(snapshot.cloudToken)
        let batch: FetchResult
        do {
            batch = try await fetch(database: container.privateCloudDatabase, zone: zone, previous: previous)
        } catch {
            guard contains(error: error, code: .changeTokenExpired), previous != nil else { throw error }
            // A full refetch only merges concrete changes. Missing rows never
            // mean "delete all"; explicit server tombstones/deletions do.
            batch = try await fetch(database: container.privateCloudDatabase, zone: zone, previous: nil)
        }
        let currentUser = try await container.userRecordID()
        guard digest(Data(currentUser.recordName.utf8)) == account else { throw MobileCloudError.accountChanged }
        let archived = try batch.token.map { try NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        return MobileCloudPull(cards: Array(batch.cards.values), removedIDs: batch.removedIDs,
                               token: archived, accountHash: account, identity: config.identity, skipped: batch.skipped)
    }

    static func message(for error: Error) -> String {
        if let known = error as? MobileCloudError { return known.errorDescription ?? "同步尚未完成，本机记录仍保留。" }
        if contains(error: error, code: .zoneNotFound) { return "该 iCloud 环境里尚未找到小贴记录区域。本机记录仍保留，请确认 Mac 与手机连接同一环境。" }
        if contains(error: error, code: .notAuthenticated) || contains(error: error, code: .permissionFailure) {
            return "无法访问该 iCloud 私人资料库，请检查账户及此安装包的同步权限。本机记录仍保留。"
        }
        return "暂时无法完成 iCloud 下载，请检查网络后重试。本机记录和同步进度仍保留。"
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func decodeToken(_ data: Data?) throws -> CKServerChangeToken? {
        guard let data else { return nil }
        guard let token = try NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data) else {
            throw MobileCloudError.invalidRecord
        }
        return token
    }

    private static func contains(error: Error, code: CKError.Code) -> Bool {
        guard let cloud = error as? CKError else { return false }
        if cloud.code == code { return true }
        if let children = cloud.partialErrorsByItemID { return children.values.contains { contains(error: $0, code: code) } }
        return false
    }

    private struct FetchResult {
        var cards: [String: DemoSnippet] = [:]
        var removedIDs: Set<String> = []
        var token: CKServerChangeToken?
        var skipped = 0
        var error: Error?
        var byteCount = 0
    }

    private final class FetchState: @unchecked Sendable {
        private let lock = NSLock()
        private var value = FetchResult()
        func update(_ body: (inout FetchResult) -> Void) { lock.lock(); defer { lock.unlock() }; body(&value) }
        func result() -> FetchResult { lock.lock(); defer { lock.unlock() }; return value }
    }

    private static func fetch(database: CKDatabase, zone: CKRecordZone.ID, previous: CKServerChangeToken?) async throws -> FetchResult {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<FetchResult, Error>) in
            let options = CKFetchRecordZoneChangesOperation.ZoneConfiguration()
            options.previousServerChangeToken = previous
            options.desiredKeys = ["document", "generation", "format"]
            options.resultsLimit = 100
            let operation = CKFetchRecordZoneChangesOperation(recordZoneIDs: [zone], configurationsByRecordZoneID: [zone: options])
            operation.fetchAllChanges = true
            operation.qualityOfService = .userInitiated
            operation.configuration.timeoutIntervalForRequest = 20
            operation.configuration.timeoutIntervalForResource = 60
            let state = FetchState()
            operation.recordWasChangedBlock = { id, result in
                guard id.zoneID == zone, id.recordName.hasPrefix("StoredClip:") else { return }
                guard state.result().error == nil else { return }
                do {
                    let record = try result.get()
                    let change = try decode(record)
                    state.update { batch in
                        switch change {
                        case .card(let card):
                            batch.byteCount += card.text.utf8.count
                            batch.cards[card.id] = card
                            batch.removedIDs.remove(card.id)
                        case .remove(let id, let skipped):
                            batch.cards.removeValue(forKey: id)
                            batch.removedIDs.insert(id)
                            if skipped { batch.skipped += 1 }
                        }
                        if batch.byteCount > 20 * 1_024 * 1_024 || batch.cards.count > 10_000 {
                            batch.error = MobileCloudError.batchTooLarge
                        }
                    }
                } catch { state.update { $0.error = $0.error ?? error } }
            }
            operation.recordWithIDWasDeletedBlock = { id, type in
                guard id.zoneID == zone, type == "XiaotieItem", id.recordName.hasPrefix("StoredClip:") else { return }
                let key = "cloud:" + id.recordName
                state.update { $0.cards.removeValue(forKey: key); $0.removedIDs.insert(key) }
            }
            operation.recordZoneFetchResultBlock = { id, result in
                guard id == zone else { return }
                switch result {
                case .success(let change): state.update { $0.token = change.serverChangeToken }
                case .failure(let error): state.update { $0.error = $0.error ?? error }
                }
            }
            operation.fetchRecordZoneChangesResultBlock = { result in
                let batch = state.result()
                if let error = batch.error { continuation.resume(throwing: error) }
                else {
                    switch result {
                    case .success: continuation.resume(returning: batch)
                    case .failure(let error): continuation.resume(throwing: error)
                    }
                }
            }
            database.add(operation)
        }
    }

    enum Change { case card(DemoSnippet), remove(String, skipped: Bool) }
    private struct Document: Decodable {
        let format: Int
        let entity: String
        let id: String
        let fields: [String: Field]
        let deleted: Bool
    }
    private struct Field: Decodable { let value: Value }
    private enum Value: Decodable {
        case null, text(String), integer(Int64), flag(Bool), date(Date), binary(sha256: String, count: Int)
        var text: String? { if case .text(let value) = self { return value }; return nil }
        var date: Date? { if case .date(let value) = self { return value }; return nil }
    }

    static func decode(_ record: CKRecord) throws -> Change {
        guard record.recordType == "XiaotieItem", let asset = record["document"] as? CKAsset,
              let file = asset.fileURL else { throw MobileCloudError.invalidRecord }
        guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 4 * 1_024 * 1_024 else {
            throw MobileCloudError.batchTooLarge
        }
        let bytes = try Data(contentsOf: file)
        guard digest(bytes) == record["generation"] as? String else { throw MobileCloudError.invalidRecord }
        let document = try JSONDecoder().decode(Document.self, from: bytes)
        guard document.format == 1, document.entity == "StoredClip", UUID(uuidString: document.id) != nil,
              document.entity + ":" + document.id == record.recordID.recordName else { throw MobileCloudError.invalidRecord }
        let key = "cloud:" + record.recordID.recordName
        if document.deleted { return .remove(key, skipped: false) }
        guard document.fields["id"]?.value.text == document.id else { throw MobileCloudError.invalidRecord }
        let kind = document.fields["kind"]?.value.text ?? ""
        guard ["text", "link", "color"].contains(kind), let text = document.fields["text"]?.value.text,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.count <= MobileLibraryStore.maximumTextLength else { return .remove(key, skipped: true) }
        let label = document.fields["label"]?.value.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = String((label.isEmpty ? text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Mac 文字记录" : label).prefix(80))
        let date = document.fields["lastCopiedAt"]?.value.date ?? document.fields["createdAt"]?.value.date ?? Date(timeIntervalSince1970: 0)
        return .card(DemoSnippet(id: key, title: title, subtitle: "iCloud 下载的 Mac 文字", symbol: kind == "link" ? "link" : "text.alignleft",
                                 tone: .mint, text: text, origin: .cloud, updatedAt: date))
    }
}
