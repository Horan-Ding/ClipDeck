import Foundation
import CoreData
import CloudKit
import CryptoKit

struct SyncVersion: Codable, Equatable, Comparable {
    var counter: Int64
    var actor: String
    var generation = 1
    static let legacy = SyncVersion(counter: 0, actor: "legacy", generation: 0)
    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.generation != rhs.generation { return lhs.generation < rhs.generation }
        return lhs.counter == rhs.counter ? lhs.actor < rhs.actor : lhs.counter < rhs.counter
    }
}

enum SyncValue: Codable, Equatable {
    case null, text(String), integer(Int64), flag(Bool), date(Date), binary(sha256: String, count: Int)

    static func capture(_ value: Any?, type: NSAttributeType) throws -> Self {
        guard let value, !(value is NSNull) else { return .null }
        switch type {
        case .stringAttributeType: return .text(value as? String ?? "")
        case .booleanAttributeType: return .flag((value as? NSNumber)?.boolValue ?? false)
        case .integer16AttributeType, .integer32AttributeType, .integer64AttributeType:
            return .integer((value as? NSNumber)?.int64Value ?? 0)
        case .dateAttributeType:
            guard let date = value as? Date else { throw SyncDataError.invalidValue }
            return .date(date)
        case .binaryDataAttributeType:
            guard let data = value as? Data else { throw SyncDataError.invalidValue }
            return .binary(sha256: data.syncDigest, count: data.count)
        default: throw SyncDataError.invalidValue
        }
    }

    var scalar: Any? {
        switch self {
        case .null, .binary: return nil
        case .text(let value): return value
        case .integer(let value): return NSNumber(value: value)
        case .flag(let value): return NSNumber(value: value)
        case .date(let value): return value
        }
    }
}

struct SyncField: Codable, Equatable {
    var value: SyncValue
    var version: SyncVersion
}

/// A deterministic merge document; binary content is kept as CKAsset instead of nested base64.
struct SyncDocument: Codable, Equatable {
    var format = 1
    var entity: String
    var id: String
    var clock: Int64 = 0
    var fields: [String: SyncField] = [:]
    var deleted = false
    var deletionVersion: SyncVersion?
    var revivesDeletion: SyncVersion?

    var key: String { Self.key(entity: entity, id: id) }
    static func key(entity: String, id: String) -> String { entity + ":" + id }
    static func identity(_ key: String) -> (entity: String, id: String)? {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, ["StoredClip", "StoredBoard"].contains(parts[0]), UUID(uuidString: parts[1]) != nil else { return nil }
        return (parts[0], parts[1])
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    mutating func update(values: [String: Any], attributes: [String: NSAttributeDescription], keys: Set<String>, actor: String, legacy: Bool = false, legacyVersion: SyncVersion = .legacy) throws {
        if !legacy { clock = max(clock, fields.values.map(\.version.counter).max() ?? 0) + 1 }
        else { clock = max(clock, legacyVersion.counter) }
        if deleted && !legacy { revivesDeletion = deletionVersion }
        deleted = false
        let version = legacy ? legacyVersion : SyncVersion(counter: clock, actor: actor)
        for key in keys {
            guard let attribute = attributes[key] else { continue }
            fields[key] = SyncField(value: try .capture(values[key], type: attribute.attributeType), version: version)
        }
    }

    mutating func markDeleted(actor: String) {
        clock = max(clock, fields.values.map(\.version.counter).max() ?? 0) + 1
        deleted = true
        deletionVersion = SyncVersion(counter: clock, actor: actor)
        revivesDeletion = nil
        // Retain versions but release old content, including sensitive text, from tombstones.
        fields = [:]
    }

    static func merged(_ lhs: Self, _ rhs: Self) throws -> Self {
        guard lhs.format == 1, rhs.format == 1, lhs.key == rhs.key else { throw SyncDataError.invalidDocument }
        if lhs.deleted || rhs.deleted {
            if lhs.deleted && rhs.deleted {
                return (lhs.deletionVersion ?? .legacy) < (rhs.deletionVersion ?? .legacy) ? rhs : lhs
            }
            let tombstone = lhs.deleted ? lhs : rhs
            let live = lhs.deleted ? rhs : lhs
            // Only an explicit undo made after observing this deletion can revive the record.
            return live.revivesDeletion == tombstone.deletionVersion && live.clock > tombstone.clock ? live : tombstone
        }
        var result = lhs
        result.clock = max(lhs.clock, rhs.clock)
        for (key, field) in rhs.fields {
            guard let old = result.fields[key] else { result.fields[key] = field; continue }
            if old.version < field.version { result.fields[key] = field }
            else if old.version == field.version && old.value != field.value {
                // Legacy seeds can have equal versions; the tie break must not depend on fetch order.
                let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
                let a = try encoder.encode(old.value), b = try encoder.encode(field.value)
                if a.lexicographicallyPrecedes(b) { result.fields[key] = field }
            }
        }
        // Content representations and their fingerprint must come from the same edit.
        let fingerprint = result.fields["fingerprint"]
        if let fingerprint, lhs.fields["fingerprint"]?.value != rhs.fields["fingerprint"]?.value {
            let content = lhs.fields["fingerprint"] == fingerprint ? lhs : rhs
            let group = ["fingerprint", "payload", "kind", "text", "thumbnail", "byteCount", "imageWidth", "imageHeight", "manual"]
            for key in group { if let field = content.fields[key] { result.fields[key] = field } }
            let valid = [lhs, rhs].filter { $0.fields["fingerprint"]?.value == fingerprint.value }
            for key in ["recognizedText", "recognitionState", "textRegions"] {
                result.fields[key] = valid.compactMap { $0.fields[key] }.max { $0.version < $1.version }
            }
        }
        result.revivesDeletion = [lhs.revivesDeletion, rhs.revivesDeletion].compactMap { $0 }.max()
        if let left = lhs.fields["lastCopiedAt"], let right = rhs.fields["lastCopiedAt"],
           case .date(let a) = left.value, case .date(let b) = right.value {
            result.fields["lastCopiedAt"] = SyncField(value: .date(max(a, b)), version: max(left.version, right.version))
        }
        return result
    }
}

enum SyncDataError: LocalizedError {
    case invalidValue, invalidDocument, missingAsset(String), accountChanged, legacyTimeout, legacyBoardConflict
    var errorDescription: String? {
        switch self {
        case .invalidValue: return L10n.tr("同步资料格式不受支持，原资料已保留。")
        case .invalidDocument: return L10n.tr("云端资料格式或版本不匹配，已暂停导入。")
        case .missingAsset(let field): return L10n.fmt("同步附件未完整读取（%@），原资料已保留。", field)
        case .accountChanged: return L10n.tr("iCloud 账户已更换，同步已暂停。请恢复原账户；本机资料仍保留。")
        case .legacyTimeout: return L10n.tr("旧版 iCloud 资料尚未收发完成，迁移已暂停；本机资料仍可使用。")
        case .legacyBoardConflict: return L10n.tr("某个旧分类已在云端删除，但本机有新编辑。迁移已暂停并保留本机资料，请先整理该分类后重试。")
        }
    }
}

extension Data {
    var syncDigest: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

enum SyncRecordCodec {
    static let recordType = "XiaotieItem"
    static func restoreSystemFields(_ data: Data?) -> CKRecord? {
        guard let data, let decoder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        decoder.requiresSecureCoding = true
        defer { decoder.finishDecoding() }
        return CKRecord(coder: decoder)
    }
    static func systemFields(_ record: CKRecord) -> Data {
        let encoder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: encoder); encoder.finishEncoding()
        return encoder.encodedData
    }
    static func make(document: SyncDocument, binary: [String: Data], zone: CKRecordZone.ID, systemFields: Data?, directory: URL) throws -> CKRecord {
        guard SyncDocument.identity(document.key) != nil else { throw SyncDataError.invalidDocument }
        let id = CKRecord.ID(recordName: document.key, zoneID: zone)
        let previous = restoreSystemFields(systemFields)
        let record = previous?.recordID == id ? previous! : CKRecord(recordType: recordType, recordID: id)
        for key in record.allKeys() { record[key] = nil }
        if previous != nil {
            // System-fields archives do not include user keys. Explicitly remove stale assets.
            for field in ["payload", "thumbnail", "textRegions", "boardOrder"] { record["blob_" + field] = nil }
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoded = try document.encoded()
        let infoURL = directory.appendingPathComponent("document.json")
        try encoded.write(to: infoURL, options: .atomic)
        record["document"] = CKAsset(fileURL: infoURL)
        record["generation"] = encoded.syncDigest as CKRecordValue
        record["format"] = NSNumber(value: 1)
        if !document.deleted {
            for (key, field) in document.fields {
                guard case .binary(let hash, let count) = field.value else { continue }
                guard key.range(of: "^[A-Za-z][A-Za-z0-9_]{0,63}$", options: .regularExpression) != nil else { throw SyncDataError.invalidDocument }
                guard let data = binary[key], data.count == count, data.syncDigest == hash else { throw SyncDataError.missingAsset(key) }
                let file = directory.appendingPathComponent(key)
                try data.write(to: file, options: .atomic)
                record["blob_" + key] = CKAsset(fileURL: file)
            }
        }
        return record
    }
    static func decode(_ record: CKRecord) throws -> (SyncDocument, [String: Data]) {
        guard record.recordType == recordType,
              let asset = record["document"] as? CKAsset, let url = asset.fileURL else { throw SyncDataError.invalidDocument }
        let bytes = try Data(contentsOf: url)
        guard bytes.syncDigest == record["generation"] as? String else { throw SyncDataError.invalidDocument }
        let document = try JSONDecoder().decode(SyncDocument.self, from: bytes)
        guard document.format == 1, document.key == record.recordID.recordName, SyncDocument.identity(document.key) != nil else { throw SyncDataError.invalidDocument }
        if !document.deleted && document.fields["id"]?.value != .text(document.id) { throw SyncDataError.invalidDocument }
        var binary: [String: Data] = [:]
        if !document.deleted {
            for (key, field) in document.fields {
                guard case .binary(let hash, let count) = field.value else { continue }
                guard let asset = record["blob_" + key] as? CKAsset, let file = asset.fileURL else { throw SyncDataError.missingAsset(key) }
                let data = try Data(contentsOf: file)
                guard data.count == count, data.syncDigest == hash else { throw SyncDataError.missingAsset(key) }
                binary[key] = data
            }
        }
        return (document, binary)
    }
}
