#if SANDBOX_CANDIDATE
import AppKit
import CloudKit

/// Isolated end-to-end client, inside the complete sandbox app. No real history or clipboard access.
@MainActor enum SandboxCloudAcceptance {
    private static weak var activeStore: ClipStore?
    static func receivePush() { activeStore?.requestSync() }
    static func run() async {
        func option(_ key: String) -> String? { SandboxCandidateAcceptance.option(key) }
        guard let session = option("--cloud-session"), session.range(of: "^[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil,
              let client = option("--cloud-client"), ["ding", "libin", "A", "B"].contains(client),
              let operation = option("--cloud-operation"), ["account", "inspect", "refresh", "seed", "watch", "pause-append", "resume", "delete", "watch-deleted", "cleanup"].contains(operation),
              Bundle.main.object(forInfoDictionaryKey: "XiaotieSandboxCandidate") as? Bool == true else { NSApp.terminate(nil); return }
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SandboxCloudAcceptance", isDirectory: true).appendingPathComponent(session, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let zoneName = "XiaotieSandboxAcceptance-" + session
        let reportURL = root.appendingPathComponent(operation + "-" + client + ".json")
        var report: [String: Any] = ["session": session, "client": client, "operation": operation, "zone": zoneName,
                                   "home": NSHomeDirectory(), "startedAt": ISO8601DateFormatter().string(from: .now)]
        var store: ClipStore?
        report["environment"] = Bundle.main.object(forInfoDictionaryKey: "CloudKitEnvironment") as? String ?? "Development"
        do {
            let identifier = Bundle.main.object(forInfoDictionaryKey: "CloudKitContainerIdentifier") as? String ?? ""
            guard CloudSyncPreferences.isConfigured(identifier) else { throw SyncDataError.invalidDocument }
            let cloud = CKContainer(identifier: identifier)
            let account = try await cloud.accountStatus()
            report["accountAvailable"] = account == .available
            guard account == .available else { throw CKError(.notAuthenticated) }
            let user = try await cloud.userRecordID()
            report["accountDigest"] = Data((session + ":" + user.recordName).utf8).syncDigest
            NSApp.registerForRemoteNotifications()
            if operation == "inspect" {
                let zones = try await cloud.privateCloudDatabase.allRecordZones()
                report["zoneCount"] = zones.count
                report["testZoneExists"] = zones.contains { $0.zoneID.zoneName == zoneName }
                report["normalRegionExists"] = zones.contains { $0.zoneID.zoneName == "XiaotieSync-v2" }
                let keys = (option("--record-ids") ?? "").split(separator: ",").map(String.init)
                try require(!keys.isEmpty && keys.count <= 10 && keys.allSatisfy { SyncDocument.identity($0) != nil })
                let zone = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
                let records = try await cloud.privateCloudDatabase.records(for: keys.map { CKRecord.ID(recordName: $0, zoneID: zone) })
                var found = 0, decoded = 0
                for result in records.values {
                    if case .success(let record) = result {
                        found += 1
                        if (try? SyncRecordCodec.decode(record)) != nil { decoded += 1 }
                    }
                }
                report["requestedRecords"] = keys.count; report["serverRecords"] = found; report["decodedRecords"] = decoded
            } else if operation == "cleanup" {
                // The name is constructed here; no caller can pass the normal region for deletion.
                for prefix in ["xiaotie.sync.", "xiaotie.wakeup."] {
                    do { _ = try await cloud.privateCloudDatabase.deleteSubscription(withID: prefix + zoneName) }
                    catch let error as CKError where error.code == .unknownItem { }
                }
                _ = try await cloud.privateCloudDatabase.deleteRecordZone(withID: CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName))
                report["testZoneDeleted"] = true
                report["testSubscriptionsDeleted"] = true
            } else if operation != "account" {
                let suite = "dev.clipdeck.sandboxcheck.cloudtest." + session + "." + client
                guard let defaults = UserDefaults(suiteName: suite) else { throw LibraryTransferError.invalidSettings }
                CloudSyncPreferences(defaults: defaults).setEnabled(true)
                var options = CloudSyncOptions()
                options.zoneName = zoneName; options.migrateLegacy = false
                let automaticSeed = operation == "seed" && option("--cloud-auto-send") == "yes"
                options.automaticallySync = ["watch", "watch-deleted"].contains(operation) || automaticSeed
                let library = ClipStore(directory: root.appendingPathComponent(client, isDirectory: true), syncDefaults: defaults, cloudOptions: options)
                store = library
                activeStore = options.automaticallySync ? library : nil
                for _ in 0..<300 where !library.ready && library.errorMessage == nil { try await Task.sleep(for: .milliseconds(100)) }
                try require(library.ready)
                let initial = library.clips.count
                report["initialClips"] = initial
                try require(library.clips.allSatisfy { $0.sourceBundleID == fixtureSource })
                try require(library.boards.allSatisfy { $0.name == "SBX-" + session })
                if operation == "seed" {
                    try require(initial == 0 && library.boards.isEmpty)
                    try seed(library, session: session)
                    if automaticSeed {
                        let start = Date.now, deadline = start.addingTimeInterval(100)
                        while library.pendingSyncCount > 0 && Date.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
                        try require(library.pendingSyncCount == 0)
                        report["automaticSend"] = true
                        report["automaticSendSeconds"] = Date.now.timeIntervalSince(start)
                    } else { try await synchronize(library) }
                } else if operation == "pause-append" {
                    try require((3...4).contains(initial))
                    try addText(library, "Queued while sending is paused " + session)
                    report["networkSendingSuspended"] = !options.automaticallySync
                    report["queuedAcrossExit"] = library.pendingSyncCount > 0
                } else if operation == "resume" || operation == "refresh" {
                    if operation == "resume" { try require((3...5).contains(initial)) }
                    try await synchronize(library)
                } else if operation == "delete" {
                    try require((4...5).contains(initial) && library.boards.count == 1)
                    try require(library.eraseLibrary())
                    try await synchronize(library)
                } else {
                    let expected = operation == "watch-deleted" ? 0 : Int(option("--expected-clips") ?? "3") ?? -1
                    try require((0...5).contains(expected))
                    if operation == "watch-deleted" { try require((4...5).contains(initial)) }
                    let start = Date.now, deadline = start.addingTimeInterval(150)
                    let expectedBoards = expected == 0 ? 0 : 1
                    while Date.now < deadline && (library.clips.count != expected || library.boards.count != expectedBoards) {
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    report["automaticReceiveSeconds"] = Date.now.timeIntervalSince(start)
                    try require(library.clips.count == expected)
                    try require(library.boards.count == expectedBoards)
                }
                let archive = try library.libraryArchive(defaults: defaults)
                report["clips"] = archive.clipCount; report["boards"] = archive.boardCount; report["images"] = archive.imageCount
                report["recordsDigest"] = try archive.recordsDigest(); report["pendingSyncCount"] = library.pendingSyncCount
                report["cloudEnabled"] = library.cloudEnabled
            }
            report["completed"] = true
        } catch {
            let error = error as NSError
            report["completed"] = false; report["errorDomain"] = error.domain; report["errorCode"] = error.code
            report["syncStatus"] = store?.syncStatus
            report["pendingSyncCount"] = store?.pendingSyncCount
            report["clips"] = store?.clips.count
        }
        try? store?.close()
        activeStore = nil
        report["finishedAt"] = ISO8601DateFormatter().string(from: .now)
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: reportURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: reportURL.path)
        }
        NSApp.terminate(nil)
    }
    private static let fixtureSource = "dev.clipdeck.sandboxcheck.cloudfixture"
    private static func require(_ valid: Bool) throws { if !valid { throw SyncDataError.invalidDocument } }
    private static func synchronize(_ store: ClipStore) async throws {
        let deadline = Date.now.addingTimeInterval(100)
        while Date.now < deadline {
            if await store.synchronizeNow() && store.pendingSyncCount == 0 { return }
            try await Task.sleep(for: .seconds(2))
        }
        throw CKError(.networkFailure)
    }
    private static func addText(_ store: ClipStore, _ text: String) throws {
        let payload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]])
        try require(store.insert(CapturedClip(payload: payload, kind: .text, text: text, sourceName: "Sandbox Cloud Fixture", sourceBundleID: fixtureSource), userInitiated: true) != nil)
    }
    private static func seed(_ store: ClipStore, session: String) throws {
        try addText(store, "Sandbox cloud sync " + session)
        guard let text = store.clips.first, let board = store.addBoard(name: "SBX-" + session) else { throw SyncDataError.invalidDocument }
        store.setPinned([text], pinned: true); store.setBoard([text], boardID: board, included: true)
        _ = store.rename(text, label: "Sandbox label")
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 48, pixelsHigh: 32, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let pixels = bitmap.bitmapData else { throw SyncDataError.invalidValue }
        for index in 0..<bitmap.bytesPerRow * bitmap.pixelsHigh { pixels[index] = UInt8(truncatingIfNeeded: index &* 37) }
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw SyncDataError.invalidValue }
        let image = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]])
        guard let imageID = store.insert(CapturedClip(payload: image, kind: .image, text: "", thumbnail: png, sourceName: "Sandbox Cloud Fixture",
            sourceBundleID: fixtureSource, imageWidth: 48, imageHeight: 32), userInitiated: true),
              let imageClip = store.clips.first(where: { $0.id == imageID }) else { throw SyncDataError.invalidDocument }
        store.setRecognizedText(imageClip.id, fingerprint: imageClip.fingerprint, result: [])
        let rich = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(session.utf8)),
            PasteRepresentation(type: NSPasteboard.PasteboardType.rtf.rawValue, data: Data("{\\rtf1\\ansi \\b \(session)\\b0}".utf8)),
            PasteRepresentation(type: NSPasteboard.PasteboardType.html.rawValue, data: Data("<b>\(session)</b>".utf8))]])
        try require(store.insert(CapturedClip(payload: rich, kind: .text, text: session, sourceName: "Sandbox Cloud Fixture", sourceBundleID: fixtureSource), userInitiated: true) != nil)
        // Exercise every optional CKAsset field before copying the schema to Production.
        store.setBoard(store.clips, boardID: board, included: true)
        store.moveClips([imageID], before: text.id, in: board)
    }
}
#endif
