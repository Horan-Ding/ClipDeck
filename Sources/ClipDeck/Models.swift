import AppKit
import CryptoKit

enum ClipKind: String, Codable, CaseIterable {
    case text, image, link, file, color

    var title: String {
        switch self {
        case .text: L10n.tr("文本")
        case .image: L10n.tr("图片")
        case .link: L10n.tr("链接")
        case .file: L10n.tr("文件")
        case .color: L10n.tr("颜色")
        }
    }

    var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .image: "photo"
        case .link: "link"
        case .file: "doc"
        case .color: "paintpalette"
        }
    }
}

struct PasteRepresentation: Codable, Equatable {
    var type: String
    var data: Data
}

struct PastePayload: Codable, Equatable {
    var items: [[PasteRepresentation]]

    var fingerprint: String {
        var hasher = SHA256()
        for item in items {
            hasher.update(data: Data("item".utf8))
            for representation in item.sorted(by: { $0.type < $1.type }) {
                let type = Data(representation.type.utf8)
                hasher.update(data: Data("\(type.count):".utf8))
                hasher.update(data: type)
                hasher.update(data: Data("\(representation.data.count):".utf8))
                hasher.update(data: representation.data)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    var byteCount: Int { items.flatMap { $0 }.reduce(0) { $0 + $1.data.count } }
}

struct CapturedClip {
    var payload: PastePayload
    var kind: ClipKind
    var text: String
    var thumbnail: Data?
    var sourceName: String
    var sourceBundleID: String
    var imageWidth: Int = 0
    var imageHeight: Int = 0
}

struct Clip: Identifiable {
    var id: String
    var fingerprint: String
    var kind: ClipKind
    var text: String
    var thumbnail: Data?
    var sourceName: String
    var sourceBundleID: String
    var createdAt: Date
    var lastCopiedAt: Date
    var byteCount: Int
    var imageWidth: Int
    var imageHeight: Int
    var pinned: Bool
    var boardIDs: Set<String>
    var label: String = ""
    var boardOrder: [String: Int] = [:]
    var deviceName: String = ""
    var recognizedText: String = ""
    var recognitionState: String = ""
    var textRegions: [ImageTextRegion] = []
    var manual = false

    var footnote: String {
        switch kind {
        case .image: "\(imageWidth) × \(imageHeight)"
        case .text: L10n.fmt("%lld 个字符", text.count)
        case .file: L10n.fmt("文件引用 · %@", ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file))
        default: sourceName
        }
    }
}

struct Pinboard: Identifiable {
    var id: String
    var name: String
    var colorIndex: Int
    var createdAt: Date
}

enum ClipFilter: Hashable {
    case history, favorites, images, board(String)

    func includes(_ clip: Clip) -> Bool {
        switch self {
        case .history: true
        case .favorites: clip.pinned
        case .images: clip.kind == .image
        case .board(let id): clip.boardIDs.contains(id)
        }
    }
}

enum ContentRules {
    static func kind(text: String, hasImage: Bool, hasFiles: Bool) -> ClipKind {
        if hasImage { return .image }
        if hasFiles { return .file }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: "^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$", options: .regularExpression) != nil {
            return .color
        }
        if !trimmed.contains(where: { $0.isWhitespace }),
           let url = URL(string: trimmed), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
           url.host != nil { return .link }
        return .text
    }

    static func matches(_ clip: Clip, query: String) -> Bool {
        query.isEmpty || [clip.text, clip.label, clip.recognizedText, clip.sourceName, clip.kind.title].contains {
            $0.localizedStandardContains(query)
        }
    }
}
