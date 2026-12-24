// Explicit remote-only CloudKit acceptance runner. Builds with the production
// sources except ClipDeckApp.swift; never monitors the system clipboard.
import AppKit
import CloudKit
import CoreData
import CryptoKit

@MainActor final class ProbeEvents {
    var completed: [(type: Int, succeeded: Bool, end: Date)] = []
    var errors: [String] = []
    var observer: NSObjectProtocol?
    init() {
        observer = NotificationCenter.default.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification,
                                                         object: nil, queue: .main) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event, let end = event.endDate else { return }
            Task { @MainActor in
                self?.completed.append((event.type.rawValue, event.succeeded, end))
                if let error = event.error as NSError? { self?.errors.append("\(error.domain):\(error.code)") }
            }
        }
    }
}

@main struct CloudSyncProbe {
    @MainActor static func main() async {
        let args = CommandLine.arguments
        guard args.count >= 6 else { print("snapshot|seed|cleanup DIRECTORY REPORT RUN_ID TIMEOUT_SECONDS"); exit(2) }
        let mode = args[1], directory = URL(fileURLWithPath: args[2]), output = URL(fileURLWithPath: args[3]), run = args[4]
        let timeout = TimeInterval(args[5]) ?? 180
        let suite = "dev.clipdeck.sync-probe.\(run)"
        guard let defaults = UserDefaults(suiteName: suite) else { exit(2) }
        defaults.set(CloudSyncPreferences.consentVersion, forKey: CloudSyncPreferences.consentKey)
        defer { defaults.removePersistentDomain(forName: suite) }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let events = ProbeEvents()
        let store = ClipStore(directory: directory, syncDefaults: defaults)
        var report: [String: Any] = ["run": run, "mode": mode, "startedAt": ISO8601DateFormatter().string(from: .now)]
        func persist() {
            report["status"] = store.syncStatus
            report["eventErrors"] = events.errors
            report["events"] = events.completed.map { ["type": $0.type, "succeeded": $0.succeeded, "endedAt": ISO8601DateFormatter().string(from: $0.end)] as [String: Any] }
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: output, options: .atomic)
            }
        }
        func fail(_ reason: String) -> Never { report["failure"] = reason; persist(); print(reason); exit(1) }
        func wait(_ condition: () -> Bool) async -> Bool {
            let deadline = Date.now.addingTimeInterval(timeout)
            while Date.now < deadline {
                if condition() { return true }
                if let error = store.errorMessage { report["storeError"] = error; return false }
                persist()
                try? await Task.sleep(for: .milliseconds(500))
            }
            return condition()
        }
        guard store.cloudEnabled else { fail("CloudKit was not configured and enabled for the isolated runner") }
        guard await wait({ store.ready }) else { fail("Store did not open") }
        guard await wait({ events.completed.contains { $0.type == 1 && $0.succeeded } }) else { fail("No successful CloudKit import before timeout") }
        store.reload()
        report["initialImportCompletedAt"] = ISO8601DateFormatter().string(from: .now)
        let labelPrefix = "CloudSyncTest:\(run):"
        let sourceID = "dev.clipdeck.cloud-sync-probe"
        if mode == "seed" {
            guard !store.clips.contains(where: { $0.label.hasPrefix(labelPrefix) }) else { fail("Run fixtures already exist; refusing duplicates") }
            let start = Date.now
            let text = "小贴 CloudKit 测试 \(run)\n第二行 😀"
            let textPayload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]])
            guard let textID = store.insert(CapturedClip(payload: textPayload, kind: .text, text: text, sourceName: "CloudKit Test", sourceBundleID: sourceID), userInitiated: true, label: labelPrefix + "text") else { fail("Text fixture save failed") }
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 96, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let pixels = bitmap.bitmapData else { fail("Image fixture creation failed") }
            for y in 0..<96 { for x in 0..<128 {
                let i = y * bitmap.bytesPerRow + x * 4
                pixels[i] = UInt8((x * 17 + y * 23) % 256); pixels[i+1] = UInt8((x * 13 + y * 7) % 256)
                pixels[i+2] = UInt8((x * y * 3) % 256); pixels[i+3] = 255
            } }
            guard let png = bitmap.representation(using: .png, properties: [:]) else { fail("PNG encode failed") }
            let imagePayload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]])
            guard store.insert(CapturedClip(payload: imagePayload, kind: .image, text: "", thumbnail: png, sourceName: "CloudKit Test", sourceBundleID: sourceID, imageWidth: 128, imageHeight: 96), userInitiated: true, label: labelPrefix + "image") != nil else { fail("Image fixture save failed") }
            let rich = PastePayload(items: [[
                PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("CloudKit rich \(run)".utf8)),
                PasteRepresentation(type: NSPasteboard.PasteboardType.rtf.rawValue, data: Data("{\\rtf1\\ansi CloudKit \\b rich\\b0 \(run)}".utf8)),
                PasteRepresentation(type: NSPasteboard.PasteboardType.html.rawValue, data: Data("<b>CloudKit rich</b> <i>\(run)</i>".utf8))
            ]])
            guard store.insert(CapturedClip(payload: rich, kind: .text, text: "CloudKit rich \(run)", sourceName: "CloudKit Test", sourceBundleID: sourceID), userInitiated: true, label: labelPrefix + "rich") != nil,
                  let board = store.addBoard(name: "同步测试-\(run)"), let clip = store.clips.first(where: { $0.id == textID }) else { fail("Rich text or board fixture save failed") }
            store.setPinned([clip], pinned: true)
            store.setBoard([clip], boardID: board, included: true)
            report["fixtureBoardID"] = board
            report["fixtureSavedAt"] = ISO8601DateFormatter().string(from: start)
            guard await wait({ events.completed.contains { $0.type == 2 && $0.succeeded && $0.end >= start } }) else { fail("Fixture export timed out") }
        } else if mode == "cleanup" {
            let start = Date.now
            let fixtures = store.clips.filter { $0.label.hasPrefix(labelPrefix) && $0.sourceBundleID == sourceID }
            guard fixtures.count == 3 else { fail("Expected exactly three owned fixtures; refusing cleanup") }
            store.delete(fixtures)
            for board in store.boards where board.name == "同步测试-\(run)" { store.removeBoard(board) }
            report["fixtureDeletionSavedAt"] = ISO8601DateFormatter().string(from: start)
            guard await wait({ events.completed.contains { $0.type == 2 && $0.succeeded && $0.end >= start } }) else { fail("Fixture deletion export timed out") }
        } else if mode != "snapshot" { fail("Unknown mode") }
        try? await Task.sleep(for: .seconds(3))
        store.reload()
        var invalid = 0, images = 0, rich = 0
        report["records"] = store.clips.map { clip -> [String: Any] in
            let payload = store.payload(for: clip)
            let actual = payload?.fingerprint ?? "missing"
            if actual != clip.fingerprint { invalid += 1 }
            if clip.kind == .image { images += 1 }
            if payload?.items.flatMap({ $0 }).contains(where: { [NSPasteboard.PasteboardType.rtf.rawValue, NSPasteboard.PasteboardType.html.rawValue].contains($0.type) }) == true { rich += 1 }
            var result: [String: Any] = ["id": clip.id, "fingerprint": clip.fingerprint, "payloadFingerprint": actual,
                                       "kind": clip.kind.rawValue, "pinned": clip.pinned, "boardIDs": clip.boardIDs.sorted()]
            if clip.sourceBundleID == sourceID && clip.label.hasPrefix(labelPrefix) {
                result["fixture"] = String(clip.label.dropFirst(labelPrefix.count))
                result["representations"] = payload?.items.flatMap { $0 }.map { ["type": $0.type, "bytes": $0.data.count, "sha256": SHA256.hash(data: $0.data).map { String(format: "%02x", $0) }.joined()] as [String: Any] } ?? []
            }
            return result
        }
        report["visibleCount"] = store.clips.count
        report["imageCount"] = images
        report["richTextCount"] = rich
        report["payloadMismatches"] = invalid
        report["finishedAt"] = ISO8601DateFormatter().string(from: .now)
        report["passed"] = invalid == 0
        persist()
        print("Cloud sync probe \(mode): visible=\(store.clips.count), payload mismatches=\(invalid)")
        try? store.close()
        exit(invalid == 0 ? 0 : 1)
    }
}
