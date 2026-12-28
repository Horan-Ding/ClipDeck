import AppKit
import CoreData
import UniformTypeIdentifiers

enum LibraryTransferError: LocalizedError {
    case invalidArchive, unsupportedVersion, invalidRecord, invalidSettings, unavailable, cloudActive, backupFailed, settingsPending
    var errorDescription: String? {
        switch self {
        case .invalidArchive: L10n.tr("备份文件损坏或不完整，没有导入。")
        case .unsupportedVersion: L10n.tr("此备份来自较新版本，请先更新小贴。")
        case .invalidRecord: L10n.tr("备份中的内容或附件未通过校验，没有导入。")
        case .invalidSettings: L10n.tr("备份设置不受支持，没有导入。")
        case .unavailable: L10n.tr("资料库尚未就绪，请稍后再试。")
        case .cloudActive: L10n.tr("请先关闭 iCloud 同步并重启小贴，再导入完整备份。")
        case .backupFailed: L10n.tr("无法创建导入前备份，已有资料未被替换。")
        case .settingsPending: L10n.tr("内容已导入，设置尚未保存完成。请重开小贴以继续恢复；导入前备份仍保留。")
        }
    }
}

/// Explicit scalar types avoid decoding arbitrary objects from user-selected files.
enum LibraryValue: Codable, Equatable {
    case null, text(String), integer(Int64), flag(Bool), date(Date), binary(Data)

    init(_ value: Any?, attribute: NSAttributeDescription) throws {
        guard let value, !(value is NSNull) else { self = .null; return }
        switch attribute.attributeType {
        case .stringAttributeType: guard let v = value as? String else { throw LibraryTransferError.invalidRecord }; self = .text(v)
        case .booleanAttributeType: guard let v = value as? NSNumber else { throw LibraryTransferError.invalidRecord }; self = .flag(v.boolValue)
        case .integer16AttributeType, .integer32AttributeType, .integer64AttributeType:
            guard let v = value as? NSNumber else { throw LibraryTransferError.invalidRecord }; self = .integer(v.int64Value)
        case .dateAttributeType: guard let v = value as? Date else { throw LibraryTransferError.invalidRecord }; self = .date(v)
        case .binaryDataAttributeType: guard let v = value as? Data else { throw LibraryTransferError.invalidRecord }; self = .binary(v)
        default: throw LibraryTransferError.invalidRecord
        }
    }
    var object: Any? {
        switch self {
        case .null: nil
        case .text(let v): v
        case .integer(let v): NSNumber(value: v)
        case .flag(let v): NSNumber(value: v)
        case .date(let v): v
        case .binary(let v): v
        }
    }
    func matches(_ attribute: NSAttributeDescription) -> Bool {
        switch (self, attribute.attributeType) {
        case (.null, _): attribute.isOptional
        case (.text, .stringAttributeType), (.flag, .booleanAttributeType), (.date, .dateAttributeType), (.binary, .binaryDataAttributeType),
             (.integer, .integer16AttributeType), (.integer, .integer32AttributeType), (.integer, .integer64AttributeType): true
        default: false
        }
    }
}

struct LibraryArchive: Codable, Equatable {
    struct Record: Codable, Equatable {
        var entity: String
        var id: String
        var values: [String: LibraryValue]
        var key: String { entity + ":" + id }
    }
    private struct Envelope: Codable {
        var format = "XiaotieLibraryBackup"
        var version = 1
        var sha256: String
        var payload: Data
    }
    static let fileExtension = "xiaotiebackup"
    static let contentType = UTType(exportedAs: "dev.clipdeck.library-backup", conformingTo: .data)
    static let maximumBytes = 512 * 1_024 * 1_024
    static let settingKeys: Set<String> = [ShelfAppearance.storageKey, "keyboardBindings", "retentionDays", "excludedBundleIDs", "alwaysPlainText"]
    var version = 1
    var createdAt = Date.now
    var records: [Record]
    var settings: [String: LibraryValue]
    var clipCount: Int { records.filter { $0.entity == "StoredClip" }.count }
    var boardCount: Int { records.filter { $0.entity == "StoredBoard" }.count }
    var imageCount: Int { records.filter { $0.values["kind"] == .text("image") }.count }

    func recordsDigest() throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(records.sorted { $0.key < $1.key }).syncDigest
    }
    func settingsDigest() throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(settings).syncDigest
    }

    func validated() throws -> Self {
        guard version == 1 else { throw LibraryTransferError.unsupportedVersion }
        guard records.count <= 100_000, Set(records.map(\.key)).count == records.count else { throw LibraryTransferError.invalidRecord }
        let model = ClipStore.model()
        for record in records {
            guard ["StoredClip", "StoredBoard"].contains(record.entity), !record.id.isEmpty, record.id.utf8.count <= 128,
                  let entity = model.entitiesByName[record.entity], record.values["id"] == .text(record.id),
                  Set(record.values.keys) == Set(entity.attributesByName.keys),
                  record.values.allSatisfy({ key, value in entity.attributesByName[key].map { value.matches($0) } == true }) else {
                throw LibraryTransferError.invalidRecord
            }
            if record.entity == "StoredClip" {
                guard case .binary(let data) = record.values["payload"], data.count <= ClipboardCapture.maxBytes * 2,
                      let payload = try? JSONDecoder().decode(PastePayload.self, from: data),
                      !payload.items.isEmpty, payload.items.allSatisfy({ !$0.isEmpty }),
                      payload.byteCount <= ClipboardCapture.maxBytes,
                      record.values["fingerprint"] == .text(payload.fingerprint),
                      record.values["byteCount"] == .integer(Int64(payload.byteCount)),
                      case .text(let kind) = record.values["kind"], ClipKind(rawValue: kind) != nil else { throw LibraryTransferError.invalidRecord }
            }
        }
        try Self.validateSettings(settings)
        return self
    }

    static func validateSettings(_ settings: [String: LibraryValue]) throws {
        guard Set(settings.keys).isSubset(of: settingKeys) else { throw LibraryTransferError.invalidSettings }
        for (key, value) in settings {
            switch (key, value) {
            case (ShelfAppearance.storageKey, .binary(let bytes)):
                guard (try? JSONDecoder().decode(ShelfAppearance.self, from: bytes)) != nil else { throw LibraryTransferError.invalidSettings }
            case ("keyboardBindings", .binary(let bytes)):
                guard let bindings = try? JSONDecoder().decode(KeyboardBindings.self, from: bytes), !bindings.hasDuplicates,
                      [bindings.activate, bindings.stack, bindings.previousBoard, bindings.nextBoard].allSatisfy({ $0.keyCode <= 127 && !$0.flags.intersection([.command, .control, .option]).isEmpty }) else { throw LibraryTransferError.invalidSettings }
            case ("retentionDays", .integer(let days)) where days >= 0 && days <= 36_500: break
            case ("excludedBundleIDs", .text(let text)) where text.utf8.count <= 65_536: break
            case ("alwaysPlainText", .flag): break
            default: throw LibraryTransferError.invalidSettings
            }
        }
    }

    static func captureSettings(_ defaults: UserDefaults) -> [String: LibraryValue] {
        var result: [String: LibraryValue] = [:]
        if let value = defaults.data(forKey: ShelfAppearance.storageKey) ?? (try? JSONEncoder().encode(ShelfAppearance.default)) { result[ShelfAppearance.storageKey] = .binary(value) }
        if let value = defaults.data(forKey: "keyboardBindings") ?? (try? JSONEncoder().encode(KeyboardBindings.defaults)) { result["keyboardBindings"] = .binary(value) }
        result["retentionDays"] = .integer(Int64(defaults.integer(forKey: "retentionDays")))
        result["excludedBundleIDs"] = .text(defaults.string(forKey: "excludedBundleIDs") ?? "com.1password.1password\ncom.agilebits.onepassword7\ncom.apple.keychainaccess")
        result["alwaysPlainText"] = .flag(defaults.bool(forKey: "alwaysPlainText"))
        return result
    }

    static func applySettings(_ settings: [String: LibraryValue], to defaults: UserDefaults) throws {
        try validateSettings(settings)
        for key in settingKeys {
            if let value = settings[key] { defaults.set(value.object, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
        guard defaults.synchronize() else { throw LibraryTransferError.settingsPending }
    }

    func encoded() throws -> Data {
        _ = try validated()
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        let payload = try encoder.encode(self)
        let bytes = try encoder.encode(Envelope(sha256: payload.syncDigest, payload: payload))
        guard bytes.count <= Self.maximumBytes else { throw LibraryTransferError.invalidArchive }
        return bytes
    }
    static func decode(_ bytes: Data) throws -> Self {
        guard bytes.count <= maximumBytes else { throw LibraryTransferError.invalidArchive }
        let decoder = PropertyListDecoder()
        guard let envelope = try? decoder.decode(Envelope.self, from: bytes), envelope.format == "XiaotieLibraryBackup" else { throw LibraryTransferError.invalidArchive }
        guard envelope.version == 1 else { throw LibraryTransferError.unsupportedVersion }
        guard envelope.payload.syncDigest == envelope.sha256,
              let archive = try? decoder.decode(Self.self, from: envelope.payload) else { throw LibraryTransferError.invalidArchive }
        return try archive.validated()
    }
    static func read(from url: URL) throws -> Self {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? maximumBytes + 1
        guard size <= maximumBytes else { throw LibraryTransferError.invalidArchive }
        return try decode(Data(contentsOf: url, options: .mappedIfSafe))
    }
    func write(to url: URL) throws {
        try encoded().write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    @MainActor static func capture(_ context: NSManagedObjectContext, defaults: UserDefaults) throws -> Self {
        var records: [Record] = []
        for entity in ["StoredClip", "StoredBoard"] {
            for object in try context.fetch(NSFetchRequest<NSManagedObject>(entityName: entity)) {
                guard let id = object.value(forKey: "id") as? String else { throw LibraryTransferError.invalidRecord }
                var values: [String: LibraryValue] = [:]
                for (key, attribute) in object.entity.attributesByName { values[key] = try LibraryValue(object.value(forKey: key), attribute: attribute) }
                records.append(Record(entity: entity, id: id, values: values))
            }
        }
        return try Self(records: records.sorted { $0.key < $1.key }, settings: captureSettings(defaults)).validated()
    }

    /// Offline exporter uses a read-only Core Data connection, never a ClipStore or cloud engine.
    @MainActor static func readLegacy(directory: URL, defaults: UserDefaults, immutableSnapshot: Bool = false) throws -> Self {
        let container = NSPersistentContainer(name: "ClipDeckExport", managedObjectModel: ClipStore.model())
        let description = NSPersistentStoreDescription(url: directory.appendingPathComponent("Clips.sqlite"))
        description.shouldAddStoreAsynchronously = false
        description.shouldMigrateStoreAutomatically = false
        description.shouldInferMappingModelAutomatically = false
        description.setOption(true as NSNumber, forKey: NSReadOnlyPersistentStoreOption)
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        container.persistentStoreDescriptions = [description]
        var failure: Error?
        container.loadPersistentStores { _, error in failure = error }
        if let failure { throw failure }
        defer {
            container.viewContext.reset()
            for store in container.persistentStoreCoordinator.persistentStores { try? container.persistentStoreCoordinator.remove(store) }
        }
        // replacePersistentStore produces a closed, private snapshot. On macOS 26.1,
        // pinning its generation can try to insert Core Data's metadata sentinel
        // through this read-only connection. No pin is needed without a writer.
        if !immutableSnapshot { try container.viewContext.setQueryGenerationFrom(.current) }
        return try capture(container.viewContext, defaults: defaults)
    }
}
