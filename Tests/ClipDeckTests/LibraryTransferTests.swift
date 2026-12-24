import AppKit
import XCTest
@testable import ClipDeck

@MainActor final class LibraryTransferTests: XCTestCase {
    private var directories: [URL] = []
    private var suites: [String] = []
    override func tearDown() {
        directories.forEach { try? FileManager.default.removeItem(at: $0) }
        suites.forEach { UserDefaults(suiteName: $0)?.removePersistentDomain(forName: $0) }
        super.tearDown()
    }
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directories.append(url); return url
    }
    private func defaults() throws -> UserDefaults {
        let suite = "LibraryTransferTests." + UUID().uuidString; suites.append(suite)
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }
    private func ready(_ store: ClipStore) async throws {
        for _ in 0..<250 where !store.ready && store.errorMessage == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(store.errorMessage); XCTAssertTrue(store.ready)
    }
    private func populated(_ directory: URL, defaults: UserDefaults, text: String = "原样迁移") async throws -> ClipStore {
        let store = ClipStore(directory: directory, syncDefaults: defaults, cloudOptions: CloudSyncOptions(migrateLegacy: false))
        try await ready(store)
        let payload = try RichTextContent.payload(NSAttributedString(string: text, attributes: [.font: NSFont.boldSystemFont(ofSize: 18)]))
        store.insert(CapturedClip(payload: payload, kind: .text, text: text, sourceName: "测试来源", sourceBundleID: "test.source"), at: Date(timeIntervalSince1970: 100), userInitiated: true, label: "标签")
        let clip = try XCTUnwrap(store.clips.first)
        store.togglePin(clip)
        let firstBoard = try XCTUnwrap(store.addBoard(name: "分类甲"))
        let secondBoard = try XCTUnwrap(store.addBoard(name: "分类乙"))
        store.toggleBoard(clip, boardID: firstBoard)
        store.moveBoard(secondBoard, before: firstBoard)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 400,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let memory = try XCTUnwrap(bitmap.bitmapData)
        // Deterministic nonuniform pixels produce a substantial binary attachment.
        var seed: UInt32 = 2345
        for index in 0..<bitmap.bytesPerRow * bitmap.pixelsHigh {
            seed = seed &* 1664525 &+ 1013904223
            memory[index] = UInt8(truncatingIfNeeded: seed >> 24)
        }
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let imagePayload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]])
        store.insert(CapturedClip(payload: imagePayload, kind: .image, text: "", thumbnail: png, sourceName: "图片来源", sourceBundleID: "test.image", imageWidth: 400, imageHeight: 400), at: Date(timeIntervalSince1970: 200))
        let image = try XCTUnwrap(store.clips.first { $0.kind == .image })
        store.setRecognizedText(image.id, fingerprint: image.fingerprint, result: [])
        ShelfAppearance(displayMode: .list, position: .center, glassStrength: 0.83).save(to: defaults)
        defaults.set(try JSONEncoder().encode(KeyboardBindings.defaults), forKey: "keyboardBindings")
        defaults.set(90, forKey: "retentionDays")
        defaults.set("test.excluded", forKey: "excludedBundleIDs")
        defaults.set(true, forKey: "alwaysPlainText")
        return store
    }

    func testCompleteArchiveRoundTripReopenAndReadonlyLegacyExport() async throws {
        let sourceRoot = try directory(), targetRoot = try directory()
        let sourceDefaults = try defaults(), targetDefaults = try defaults()
        sourceDefaults.set(1, forKey: PrivacyPreferences.versionKey)
        sourceDefaults.set(1, forKey: CloudSyncPreferences.consentKey)
        let source = try await populated(sourceRoot, defaults: sourceDefaults)
        let expected = try source.libraryArchive(defaults: sourceDefaults)
        let file = sourceRoot.appendingPathComponent("export.xiaotiebackup")
        try expected.write(to: file)
        XCTAssertEqual(try LibraryArchive.read(from: file), expected)
        let before = try Data(contentsOf: sourceRoot.appendingPathComponent("Clips.sqlite")).syncDigest
        let readOnly = try LibraryArchive.readLegacy(directory: sourceRoot, defaults: sourceDefaults)
        XCTAssertEqual(readOnly.records, expected.records)
        XCTAssertEqual(try Data(contentsOf: sourceRoot.appendingPathComponent("Clips.sqlite")).syncDigest, before)
        let target = ClipStore(directory: targetRoot, syncDefaults: targetDefaults, cloudOptions: CloudSyncOptions(migrateLegacy: false))
        try await ready(target)
        let receipt = try target.importLibrary(try LibraryArchive.read(from: file), defaults: targetDefaults)
        XCTAssertEqual(receipt.clipCount, 2); XCTAssertEqual(receipt.boardCount, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: receipt.backupURL.path))
        XCTAssertFalse(PrivacyPreferences(defaults: targetDefaults).allowsRecording)
        XCTAssertFalse(CloudSyncPreferences(defaults: targetDefaults).enabled)
        try target.close()
        let reopened = ClipStore(directory: targetRoot, syncDefaults: targetDefaults, cloudOptions: CloudSyncOptions(migrateLegacy: false))
        try await ready(reopened)
        let actual = try reopened.libraryArchive(defaults: targetDefaults)
        XCTAssertEqual(actual.records, expected.records); XCTAssertEqual(actual.settings, expected.settings)
        XCTAssertEqual(try source.libraryArchive(defaults: sourceDefaults).records, expected.records)
        try source.close(); try reopened.close()
    }

    func testRepeatedImportKeepsRecordIDsAndBackupRestoresPreviousTarget() async throws {
        let sourceDefaults = try defaults(), targetDefaults = try defaults()
        let source = try await populated(try directory(), defaults: sourceDefaults)
        let target = try await populated(try directory(), defaults: targetDefaults, text: "目标原资料")
        let expected = try source.libraryArchive(defaults: sourceDefaults)
        let old = try target.libraryArchive(defaults: targetDefaults)
        let receipt = try target.importLibrary(expected, defaults: targetDefaults)
        _ = try target.importLibrary(expected, defaults: targetDefaults)
        XCTAssertEqual(try target.libraryArchive(defaults: targetDefaults).records, expected.records)
        _ = try target.importLibrary(LibraryArchive.read(from: receipt.backupURL), defaults: targetDefaults)
        XCTAssertEqual(try target.libraryArchive(defaults: targetDefaults).records, old.records)
        XCTAssertEqual(try target.libraryArchive(defaults: targetDefaults).settings, old.settings)
        try source.close(); try target.close()
    }

    func testCorruptionFutureVersionAndInvalidPayloadLeaveTargetUntouched() async throws {
        let defaults = try defaults()
        let target = try await populated(try directory(), defaults: defaults)
        let original = try target.libraryArchive(defaults: defaults)
        var encoded = try original.encoded()
        encoded[encoded.count / 2] ^= 0xFF
        XCTAssertThrowsError(try LibraryArchive.decode(encoded))
        var future = original; future.version = 2
        XCTAssertThrowsError(try target.importLibrary(future, defaults: defaults))
        var bad = original
        let index = try XCTUnwrap(bad.records.firstIndex { $0.entity == "StoredClip" })
        bad.records[index].values["payload"] = .binary(Data("corrupt".utf8))
        XCTAssertThrowsError(try target.importLibrary(bad, defaults: defaults))
        var unsafe = original; unsafe.settings[CloudSyncPreferences.consentKey] = .integer(1)
        XCTAssertThrowsError(try target.importLibrary(unsafe, defaults: defaults))
        XCTAssertEqual(try target.libraryArchive(defaults: defaults).records, original.records)
        XCTAssertEqual(try target.libraryArchive(defaults: defaults).settings, original.settings)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(target.libraryBackupDirectory).path))
        try target.close()
    }

    func testFailureBeforeCommitRollsBackContentAndSettings() async throws {
        let sourceDefaults = try defaults(), targetDefaults = try defaults()
        let source = try await populated(try directory(), defaults: sourceDefaults)
        let target = try await populated(try directory(), defaults: targetDefaults, text: "失败前原数据")
        targetDefaults.set(30, forKey: "retentionDays")
        let before = try target.libraryArchive(defaults: targetDefaults)
        let incoming = try source.libraryArchive(defaults: sourceDefaults)
        XCTAssertThrowsError(try target.importLibrary(incoming, defaults: targetDefaults) { stage in
            if stage == "beforeCommit" { throw CocoaError(.fileWriteOutOfSpace) }
        })
        XCTAssertEqual(try target.libraryArchive(defaults: targetDefaults).records, before.records)
        XCTAssertEqual(try target.libraryArchive(defaults: targetDefaults).settings, before.settings)
        try source.close(); try target.close()
    }

    func testCrashAfterContentCommitCompletesSettingsOnReopen() async throws {
        let sourceDefaults = try defaults(), targetDefaults = try defaults()
        let source = try await populated(try directory(), defaults: sourceDefaults)
        let root = try directory()
        let target = try await populated(root, defaults: targetDefaults, text: "原来的")
        targetDefaults.set(30, forKey: "retentionDays")
        let incoming = try source.libraryArchive(defaults: sourceDefaults)
        XCTAssertThrowsError(try target.importLibrary(incoming, defaults: targetDefaults) { stage in
            if stage == "afterCommit" { throw CocoaError(.userCancelled) }
        })
        XCTAssertEqual(targetDefaults.integer(forKey: "retentionDays"), 30)
        try target.close()
        let reopened = ClipStore(directory: root, syncDefaults: targetDefaults, cloudOptions: CloudSyncOptions(migrateLegacy: false))
        try await ready(reopened)
        XCTAssertEqual(try reopened.libraryArchive(defaults: targetDefaults).records, incoming.records)
        XCTAssertEqual(try reopened.libraryArchive(defaults: targetDefaults).settings, incoming.settings)
        XCTAssertNotNil(reopened.libraryTransferNotice)
        try source.close(); try reopened.close()
    }

    func testBackupCreationFailurePreventsReplacement() async throws {
        let defaults = try defaults(), sourceDefaults = try self.defaults()
        let target = try await populated(try directory(), defaults: defaults)
        let source = try await populated(try directory(), defaults: sourceDefaults, text: "新数据")
        let before = try target.libraryArchive(defaults: defaults)
        let notDirectory = try directory().appendingPathComponent("file")
        try Data("occupied".utf8).write(to: notDirectory)
        XCTAssertThrowsError(try target.importLibrary(source.libraryArchive(defaults: sourceDefaults), defaults: defaults, backupDirectory: notDirectory))
        XCTAssertEqual(try target.libraryArchive(defaults: defaults).records, before.records)
        XCTAssertEqual(try target.libraryArchive(defaults: defaults).settings, before.settings)
        try target.close(); try source.close()
    }

    func testPrivacyEraseAlsoRemovesAutomaticImportBackups() async throws {
        let targetDefaults = try defaults(), sourceDefaults = try defaults()
        let source = try await populated(try directory(), defaults: sourceDefaults)
        let target = try await populated(try directory(), defaults: targetDefaults, text: "删除前")
        let receipt = try target.importLibrary(source.libraryArchive(defaults: sourceDefaults), defaults: targetDefaults)
        XCTAssertTrue(FileManager.default.fileExists(atPath: receipt.backupURL.path))
        XCTAssertTrue(target.eraseLibrary())
        XCTAssertTrue(target.clips.isEmpty); XCTAssertTrue(target.boards.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: receipt.backupURL.path))
        try source.close(); try target.close()
    }
}
