// Remote-only read-only backup utility. Never opens a cloud engine or records clipboard contents.
import AppKit

@main struct LibraryTransferExporter {
    @MainActor static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 4, let defaults = UserDefaults(suiteName: arguments[2]) else {
            throw LibraryTransferError.invalidSettings
        }
        let source = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let destination = URL(fileURLWithPath: arguments[3])
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw LibraryTransferError.backupFailed }
        let archive = try LibraryArchive.readLegacy(directory: source, defaults: defaults)
        try archive.write(to: destination)
        let reread = try LibraryArchive.read(from: destination)
        guard reread == archive else { throw LibraryTransferError.invalidArchive }
        let summary: [String: Any] = ["clips": archive.clipCount, "boards": archive.boardCount, "images": archive.imageCount,
                                     "sha256": try Data(contentsOf: destination).syncDigest, "recordsDigest": try archive.recordsDigest(),
                                     "settingsDigest": try archive.settingsDigest(), "sourceReadOnly": true]
        print(String(decoding: try JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]), as: UTF8.self))
    }
}
