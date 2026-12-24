import Foundation

enum MobileLibraryError: LocalizedError {
    case sharedContainerUnavailable, unsupportedFormat, invalidCard, tooLarge

    var errorDescription: String? {
        switch self {
        case .sharedContainerUnavailable: "小贴的共享资料库尚不可用，请先打开主 App。"
        case .unsupportedFormat: "资料库格式无法读取，原文件已保留。"
        case .invalidCard: "文字不能为空，标题或文字内容过长。"
        case .tooLarge: "资料库过大，原文件已保留。"
        }
    }
}

/// Keyboard and intents read a single atomic snapshot. Only the containing app writes.
/// No host-field text, keyboard events or system clipboard are read by this service.
enum MobileLibraryStore {
    static let appGroup = "group.dev.xiaotie.autofilldemo"
    static let maximumCards = 200
    static let maximumTextLength = 65_536
    private static let maximumFileBytes = 24 * 1_024 * 1_024

    struct Snapshot: Codable, Sendable, Equatable {
        var format = 1
        var cards = DemoSnippet.all
        var cloudEnabled = false
        var cloudToken: Data?
        var cloudAccountHash: String?
        var cloudIdentity: String?
        var cloudLastSuccess: Date?
    }

    static var sharedContainerAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil
    }

    private static func fileURL(directory: URL? = nil) throws -> URL {
        let root: URL
        if let directory {
            root = directory
        } else if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            root = group.appendingPathComponent("MobileLibrary", isDirectory: true)
        } else {
            // The app can still manage local cards before provisioning is complete.
            // An extension must not create an unrelated private "shared" library.
            guard Bundle.main.bundleURL.pathExtension != "appex" else {
                throw MobileLibraryError.sharedContainerUnavailable
            }
            root = try privateDirectory()
        }
        return root.appendingPathComponent("library-v1.json")
    }

    static func read(directory: URL? = nil) throws -> Snapshot {
        let url = try fileURL(directory: directory)
        guard FileManager.default.fileExists(atPath: url.path) else { return Snapshot() }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maximumFileBytes else { throw MobileLibraryError.tooLarge }
        let value = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: url))
        guard value.format == 1, value.cards.count <= maximumCards,
              Set(value.cards.map(\.id)).count == value.cards.count else { throw MobileLibraryError.unsupportedFormat }
        for card in value.cards { try validate(card) }
        return value
    }

    static func load() -> [DemoSnippet] {
        // An unreadable existing file is not silently replaced with demo fixtures.
        (try? read().cards) ?? []
    }

    static func save(_ snapshot: Snapshot, directory: URL? = nil) throws {
        guard snapshot.format == 1, snapshot.cards.count <= maximumCards,
              Set(snapshot.cards.map(\.id)).count == snapshot.cards.count else { throw MobileLibraryError.unsupportedFormat }
        for card in snapshot.cards { try validate(card) }
        let url = try fileURL(directory: directory)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(snapshot)
        guard data.count <= maximumFileBytes else { throw MobileLibraryError.tooLarge }
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
        var protectedURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? protectedURL.setResourceValues(values)
    }

    static func bootstrap() throws {
        let url = try fileURL()
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        // Preserve cards created with an earlier local-only provisioning build.
        // Migration is performed only by the app, after shared storage appears.
        if sharedContainerAvailable, Bundle.main.bundleURL.pathExtension != "appex" {
            let previousDirectory = try privateDirectory()
            let previousFile = previousDirectory.appendingPathComponent("library-v1.json")
            if FileManager.default.fileExists(atPath: previousFile.path) {
                let old = try read(directory: previousDirectory)
                try save(old)
                guard try read() == old else { throw MobileLibraryError.unsupportedFormat }
                try FileManager.default.removeItem(at: previousFile)
                return
            }
        }
        try save(Snapshot())
    }

    private static func privateDirectory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                   appropriateFor: nil, create: true)
            .appendingPathComponent("MobileLibrary", isDirectory: true)
    }

    static func upsert(_ card: DemoSnippet, in snapshot: inout Snapshot) throws {
        try validate(card)
        snapshot.cards.removeAll { $0.id == card.id }
        snapshot.cards.insert(card, at: 0)
        snapshot.cards = Array(snapshot.cards.prefix(maximumCards))
    }

    /// Deletes only a downloaded local copy; it never sends a CloudKit deletion.
    static func remove(ids: Set<String>, from snapshot: inout Snapshot) {
        snapshot.cards.removeAll { ids.contains($0.id) }
    }

    static func validate(_ card: DemoSnippet) throws {
        guard !card.id.isEmpty, card.id.count <= 200, !card.title.isEmpty, card.title.count <= 120,
              card.subtitle.count <= 200, card.symbol.count <= 80,
              !card.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              card.text.count <= maximumTextLength else { throw MobileLibraryError.invalidCard }
    }
}
