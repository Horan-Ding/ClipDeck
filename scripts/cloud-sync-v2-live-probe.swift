// Remote-only fixture producer. The other physical Mac runs the normal application.
import AppKit
import Foundation

@main struct LiveSyncProbe {
    @MainActor static func main() async {
        let args = CommandLine.arguments
        guard args.count == 5, ["seed", "cleanup"].contains(args[1]) else { exit(2) }
        let root = URL(fileURLWithPath: args[2]), output = URL(fileURLWithPath: args[3]), run = args[4]
        let suite = "dev.clipdeck.live-probe." + run
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(CloudSyncPreferences.consentVersion, forKey: CloudSyncPreferences.consentKey)
        _ = NSApplication.shared; NSApp.setActivationPolicy(.prohibited)
        var options = CloudSyncOptions(); options.migrateLegacy = false; options.automaticallySync = false
        let store = ClipStore(directory: root, syncDefaults: defaults, cloudOptions: options)
        var result: [String: Any] = ["run": run, "mode": args[1], "startedAt": timestamp()]
        let source = "dev.clipdeck.cloud-sync-probe", prefix = "CloudSyncTest:" + run + ":"
        func require(_ value: Bool, _ message: String) throws {
            if !value { throw NSError(domain: "LiveSyncProbe", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        }
        func sync() async throws { try require(await store.synchronizeNow(), store.syncStatus) }
        func textPayload(_ text: String) -> PastePayload {
            PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]])
        }
        do {
            for _ in 0..<300 where !store.ready && store.errorMessage == nil { try await Task.sleep(for: .milliseconds(100)) }
            try require(store.ready, store.errorMessage ?? "Store unavailable")
            try await sync()
            try require(!store.clips.isEmpty, "Production migration must complete before this probe")
            if args[1] == "seed" {
                try require(!store.clips.contains(where: { $0.sourceBundleID == source && $0.label.hasPrefix(prefix) }), "Run fixtures already exist")
                result["fixtureSavedAt"] = timestamp()
                let text = "小贴 CKSyncEngine 双机测试 \(run)\n第二行 😀"
                guard let id = store.insert(CapturedClip(payload: textPayload(text), kind: .text, text: text, sourceName: "CloudKit Test", sourceBundleID: source), userInitiated: true, label: prefix + "text"),
                      let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 96, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let pixels = bitmap.bitmapData else { throw SyncDataError.invalidValue }
                for i in 0..<(bitmap.bytesPerRow * 96) { pixels[i] = UInt8((i * 19 + i / 13) % 256) }
                guard let png = bitmap.representation(using: .png, properties: [:]) else { throw SyncDataError.invalidValue }
                let image = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]])
                try require(store.insert(CapturedClip(payload: image, kind: .image, text: "", thumbnail: png, sourceName: "CloudKit Test", sourceBundleID: source, imageWidth: 128, imageHeight: 96), userInitiated: true, label: prefix + "image") != nil, "Image save failed")
                let rich = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(run.utf8)),
                                                PasteRepresentation(type: NSPasteboard.PasteboardType.html.rawValue, data: Data("<b>\(run)</b>".utf8)),
                                                PasteRepresentation(type: NSPasteboard.PasteboardType.rtf.rawValue, data: Data("{\\rtf1\\ansi \\b \(run)\\b0}".utf8))]])
                try require(store.insert(CapturedClip(payload: rich, kind: .text, text: run, sourceName: "CloudKit Test", sourceBundleID: source), userInitiated: true, label: prefix + "rich") != nil, "Rich text save failed")
                guard let board = store.addBoard(name: "同步测试-" + run), let clip = store.clips.first(where: { $0.id == id }) else { throw SyncDataError.invalidDocument }
                store.setPinned([clip], pinned: true); store.setBoard([clip], boardID: board, included: true)
                result["fixtureBoardID"] = board
                try await sync()
                result["records"] = try store.clips.filter { $0.sourceBundleID == source && $0.label.hasPrefix(prefix) }.map { clip -> [String: Any] in
                    guard let payload = store.payload(for: clip) else { throw SyncDataError.invalidDocument }
                    return ["id": clip.id, "fixture": String(clip.label.dropFirst(prefix.count)), "fingerprint": clip.fingerprint,
                            "payloadFingerprint": payload.fingerprint, "pinned": clip.pinned, "boardIDs": clip.boardIDs.sorted(),
                            "representations": payload.items.flatMap { $0 }.map { ["type": $0.type, "bytes": $0.data.count, "sha256": $0.data.syncDigest] as [String: Any] }]
                }
            } else {
                let fixtures = store.clips.filter { $0.sourceBundleID == source && $0.label.hasPrefix(prefix) }
                try require(fixtures.count == 3, "Expected exactly three owned fixtures; refusing cleanup")
                result["fixtureDeletionSavedAt"] = timestamp()
                store.delete(fixtures)
                for board in store.boards where board.name == "同步测试-" + run { store.removeBoard(board) }
                try await sync()
            }
            result["passed"] = true
        } catch {
            result["passed"] = false; result["failure"] = error.localizedDescription
        }
        result["status"] = store.syncStatus; result["finishedAt"] = timestamp()
        try? store.close(); defaults.removePersistentDomain(forName: suite)
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .prettyPrinted]) { try? data.write(to: output, options: .atomic) }
        print("Live CKSyncEngine probe passed: \(result["passed"] as? Bool ?? false)")
        if result["passed"] as? Bool != true { exit(1) }
    }
    static func timestamp() -> String { ISO8601DateFormatter().string(from: .now) }
}
