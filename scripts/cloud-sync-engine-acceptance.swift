// Build/run only on an explicitly selected remote Mac, with a development profile.
import AppKit
import CloudKit
import CoreData

@main struct SyncEngineAcceptance {
    @MainActor static func main() async {
        let args = CommandLine.arguments
        guard args.count == 5, ["pair", "migration"].contains(args[1]) else {
            print("pair|migration ROOT REPORT RUN_ID"); exit(2)
        }
        let root = URL(fileURLWithPath: args[2]), output = URL(fileURLWithPath: args[3]), run = args[4]
        guard run.range(of: "^[A-Za-z0-9-]{1,80}$", options: .regularExpression) != nil else { exit(2) }
        let zoneName = "XiaotieAcceptance-" + run
        let suite = "dev.clipdeck.engine-test." + run
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(CloudSyncPreferences.consentVersion, forKey: CloudSyncPreferences.consentKey)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        var first: ClipStore?, second: ClipStore?
        var report: [String: Any] = ["run": run, "zone": zoneName, "mode": args[1], "startedAt": timestamp()]
        var checks: [[String: Any]] = []
        let containerID = Bundle.main.object(forInfoDictionaryKey: "CloudKitContainerIdentifier") as? String ?? ""
        let database = CKContainer(identifier: containerID).privateCloudDatabase

        func checkpoint(_ name: String, _ fields: [String: Any] = [:]) {
            checks.append(fields.merging(["check": name, "at": timestamp()]) { _, new in new })
            report["checks"] = checks
            if let bytes = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? bytes.write(to: output, options: .atomic) }
            print(name)
        }
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw NSError(domain: "SyncAcceptance", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        }
        func ready(_ store: ClipStore) async throws {
            for _ in 0..<300 {
                if store.ready { return }
                if let error = store.errorMessage { throw NSError(domain: "SyncAcceptance", code: 2, userInfo: [NSLocalizedDescriptionKey: error]) }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw SyncDataError.legacyTimeout
        }
        func sync(_ store: ClipStore, fetch: Bool = true) async throws {
            try require(await store.synchronizeNow(fetch: fetch), store.syncStatus)
        }
        func payload(_ text: String) -> PastePayload {
            PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]])
        }
        func assertEqualStores(_ a: ClipStore, _ b: ClipStore) throws {
            let left = Dictionary(uniqueKeysWithValues: a.clips.map { ($0.id, $0) })
            let right = Dictionary(uniqueKeysWithValues: b.clips.map { ($0.id, $0) })
            try require(Set(left.keys) == Set(right.keys), "Record identities differ")
            for (id, clip) in left {
                guard let other = right[id] else { throw SyncDataError.invalidDocument }
                try require(a.payload(for: clip) == b.payload(for: other), "Original payload differs")
                try require(clip.pinned == other.pinned && clip.boardIDs == other.boardIDs && clip.label == other.label, "Collections or label differ")
                try require(clip.thumbnail == other.thumbnail, "Thumbnail differs")
                try require(clip.kind == other.kind && clip.text == other.text && clip.manual == other.manual, "Content metadata differs")
                try require(clip.createdAt == other.createdAt && clip.lastCopiedAt == other.lastCopiedAt, "History dates differ")
                try require(clip.sourceName == other.sourceName && clip.sourceBundleID == other.sourceBundleID && clip.deviceName == other.deviceName, "Source or device metadata differs")
                try require(clip.byteCount == other.byteCount && clip.imageWidth == other.imageWidth && clip.imageHeight == other.imageHeight, "Image dimensions or byte count differ")
                try require(clip.boardOrder == other.boardOrder && clip.recognizedText == other.recognizedText && clip.recognitionState == other.recognitionState, "Ordering or OCR metadata differs")
                let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
                try require(try encoder.encode(clip.textRegions) == encoder.encode(other.textRegions), "OCR regions differ")
            }
            try require(Set(a.boards.map(\.id)) == Set(b.boards.map(\.id)), "Board identities differ")
            for board in a.boards {
                guard let other = b.boards.first(where: { $0.id == board.id }) else { throw SyncDataError.invalidDocument }
                try require(board.name == other.name && board.colorIndex == other.colorIndex && board.createdAt == other.createdAt, "Board metadata differs")
            }
        }

        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var options = CloudSyncOptions()
            options.zoneName = zoneName; options.automaticallySync = false; options.migrateLegacy = args[1] == "migration"
            let a = ClipStore(directory: root.appendingPathComponent("A"), syncDefaults: defaults, cloudOptions: options)
            first = a
            try await ready(a)
            let beforeMigrationCount = a.clips.count
            try await sync(a)
            let initial = Dictionary(uniqueKeysWithValues: a.clips.map { ($0.id, $0.fingerprint) })
            checkpoint("first-client-synced", ["baselineBeforeMigration": beforeMigrationCount, "baseline": initial.count])
            options.migrateLegacy = false
            let b = ClipStore(directory: root.appendingPathComponent("B"), syncDefaults: defaults, cloudOptions: options)
            second = b
            try await ready(b); try await sync(b)
            try assertEqualStores(a, b)
            checkpoint("initial-download-integrity", ["records": b.clips.count])

            let start = Date.now
            let textPayload = payload("小贴主动同步测试 \(run)\n第二行 😀")
            guard let textID = a.insert(CapturedClip(payload: textPayload, kind: .text, text: "active sync test", sourceName: "Sync Acceptance", sourceBundleID: "dev.clipdeck.engine-acceptance"), userInitiated: true, label: "sync-test-" + run) else { throw SyncDataError.invalidDocument }
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let bytes = bitmap.bitmapData else { throw SyncDataError.invalidValue }
            for i in 0..<(bitmap.bytesPerRow * 64) { bytes[i] = UInt8((i * 17 + i / 11) % 256) }
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw SyncDataError.invalidValue }
            let imagePayload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]])
            guard let imageID = a.insert(CapturedClip(payload: imagePayload, kind: .image, text: "", thumbnail: png, sourceName: "Sync Acceptance", sourceBundleID: "dev.clipdeck.engine-acceptance", imageWidth: 64, imageHeight: 64), userInitiated: true) else { throw SyncDataError.invalidDocument }
            let rich = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(run.utf8)),
                                            PasteRepresentation(type: NSPasteboard.PasteboardType.html.rawValue, data: Data("<b>\(run)</b>".utf8)),
                                            PasteRepresentation(type: NSPasteboard.PasteboardType.rtf.rawValue, data: Data("{\\rtf1\\ansi \\b \(run)\\b0}".utf8))]])
            guard let richID = a.insert(CapturedClip(payload: rich, kind: .text, text: run, sourceName: "Sync Acceptance", sourceBundleID: "dev.clipdeck.engine-acceptance"), userInitiated: true),
                  let boardID = a.addBoard(name: "测试-" + run), let text = a.clips.first(where: { $0.id == textID }) else { throw SyncDataError.invalidDocument }
            a.setPinned([text], pinned: true); a.setBoard([text], boardID: boardID, included: true)
            try await sync(a); try await sync(b)
            try assertEqualStores(a, b)
            checkpoint("text-image-richtext-and-collections", ["elapsedSeconds": Date.now.timeIntervalSince(start)])

            // Save with stale server tags deliberately: the second writer must resolve a real conflict.
            _ = a.rename(a.clips.first(where: { $0.id == textID })!, label: "renamed on A")
            b.setPinned([b.clips.first(where: { $0.id == textID })!], pinned: false)
            try await sync(a, fetch: false); try await sync(b, fetch: false); try await sync(a)
            try assertEqualStores(a, b)
            try require(a.clips.first(where: { $0.id == textID })?.label == "renamed on A", "Rename lost to concurrent favorite change")
            try require(a.clips.first(where: { $0.id == textID })?.pinned == false, "Favorite change lost to rename")
            checkpoint("server-record-conflict-preserves-independent-fields")

            b.delete(b.clips.first(where: { $0.id == textID })!)
            _ = a.rename(a.clips.first(where: { $0.id == textID })!, label: "stale offline rename")
            try await sync(b, fetch: false); try await sync(a, fetch: false)
            try require(!a.clips.contains(where: { $0.id == textID }), "Offline edit resurrected a deleted record")
            try require(b.undo(), "Explicit undo failed")
            try await sync(b); try await sync(a)
            try require(a.clips.contains(where: { $0.id == textID }), "Explicit undo did not restore the deleted record")
            checkpoint("deletion-wins-and-explicit-undo-restores")

            // Queue an edit, exit its store session without sending, then resume from persisted state.
            let queued = payload("queued across restart " + run)
            guard let queuedID = a.insert(CapturedClip(payload: queued, kind: .text, text: run, sourceName: "Sync Acceptance", sourceBundleID: "dev.clipdeck.engine-acceptance"), userInitiated: true) else { throw SyncDataError.invalidDocument }
            try a.close(); first = nil
            let restarted = ClipStore(directory: root.appendingPathComponent("A"), syncDefaults: defaults, cloudOptions: options)
            first = restarted
            try await ready(restarted); try await sync(restarted); try await sync(b)
            try require(b.clips.contains(where: { $0.id == queuedID }), "Queued write was lost at restart")
            checkpoint("durable-outbox-and-cursor-restart")

            let fixtureIDs = Set([textID, imageID, richID, queuedID])
            restarted.delete(restarted.clips.filter { fixtureIDs.contains($0.id) })
            if let board = restarted.boards.first(where: { $0.id == boardID }) { restarted.removeBoard(board) }
            try await sync(restarted); try await sync(b)
            try require(!b.clips.contains(where: { fixtureIDs.contains($0.id) }), "Fixture deletion failed to propagate")
            let imageTombstone = try await database.record(for: CKRecord.ID(recordName: SyncDocument.key(entity: "StoredClip", id: imageID), zoneID: CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)))
            try require(imageTombstone.allKeys().allSatisfy { !$0.hasPrefix("blob_") }, "Deleted record retained binary asset fields")
            for (id, fingerprint) in initial {
                try require(b.clips.contains(where: { $0.id == id && b.payload(for: $0)?.fingerprint == fingerprint }), "A baseline payload was lost")
            }
            checkpoint("deletion-assets-cleared-and-baseline-preserved")
            report["passed"] = true
        } catch {
            report["passed"] = false
            report["failure"] = error.localizedDescription
            report["sourceStatus"] = first?.syncStatus ?? "not started"
            report["receiverStatus"] = second?.syncStatus ?? "not started"
        }
        try? first?.close(); try? second?.close()
        // Only this freshly-created, named acceptance zone is disposable.
        if zoneName.hasPrefix("XiaotieAcceptance-") {
            do { _ = try await database.deleteRecordZone(withID: CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)); report["temporaryZoneDeleted"] = true }
            catch { report["temporaryZoneDeleted"] = false }
        }
        defaults.removePersistentDomain(forName: suite)
        report["checks"] = checks; report["finishedAt"] = timestamp()
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted]) { try? data.write(to: output, options: .atomic) }
        print("CKSyncEngine acceptance passed: \(report["passed"] as? Bool ?? false)")
        if report["passed"] as? Bool != true { exit(1) }
    }

    private static func timestamp() -> String { ISO8601DateFormatter().string(from: .now) }
}
