import AppKit
import XCTest
@testable import ClipDeck

@MainActor final class PrivacyTests: XCTestCase {
    private func ready(_ store: ClipStore) async throws {
        for _ in 0..<150 where !store.ready { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(store.ready)
    }
    private func capture(_ text: String) -> CapturedClip {
        CapturedClip(payload: PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]]),
                     kind: .text, text: text, sourceName: "Test", sourceBundleID: "test")
    }

    func testCaptureIsBlockedUntilConsentAndAfterPersistentWithdrawal() async throws {
        let suite = "PrivacyTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ClipStore(inMemory: true)
        try await ready(store)
        let controller = AppController(demo: false, store: store, privacyDefaults: defaults)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("before consent", forType: .string)
        controller.captureClipboard(pasteboard, source: nil)
        XCTAssertTrue(store.clips.isEmpty)
        controller.acceptRecording()
        XCTAssertTrue(PrivacyPreferences(defaults: defaults).allowsRecording)
        pasteboard.clearContents(); pasteboard.setString("after consent", forType: .string)
        controller.captureClipboard(pasteboard, source: nil)
        XCTAssertEqual(store.clips.map(\.text), ["after consent"])
        controller.withdrawRecording()
        pasteboard.clearContents(); pasteboard.setString("after withdrawal", forType: .string)
        controller.captureClipboard(pasteboard, source: nil)
        XCTAssertEqual(store.clips.count, 1)
        XCTAssertFalse(PrivacyPreferences(defaults: defaults).allowsRecording)
        let restarted = AppController(demo: false, store: store, privacyDefaults: defaults)
        restarted.captureClipboard(pasteboard, source: nil)
        XCTAssertEqual(store.clips.count, 1)
    }

    func testEraseRemovesPinnedManualImagesBoardsUndoAndStackAcrossReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "PrivacyTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ClipStore(directory: directory)
        try await ready(store)
        store.insert(capture("private text"), userInitiated: true)
        let oldClip = try XCTUnwrap(store.clips.first)
        store.togglePin(oldClip)
        let board = try XCTUnwrap(store.addBoard(name: "Private"))
        store.toggleBoard(oldClip, boardID: board)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let imagePayload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]])
        store.insert(CapturedClip(payload: imagePayload, kind: .image, text: "", thumbnail: png,
                                  sourceName: "Test", sourceBundleID: "test", imageWidth: 8, imageHeight: 8))
        XCTAssertNotNil(store.undoActionName)
        let controller = AppController(demo: false, store: store, privacyDefaults: defaults)
        controller.acceptRecording()
        controller.pasteStack.isActive = true
        XCTAssertTrue(controller.pasteStack.append(oldClip, payload: try XCTUnwrap(store.payload(for: oldClip))))
        XCTAssertTrue(controller.eraseLibrary())
        XCTAssertTrue(store.clips.isEmpty); XCTAssertTrue(store.boards.isEmpty)
        XCTAssertFalse(store.undo()); XCTAssertFalse(store.redo())
        XCTAssertNil(store.payload(for: oldClip))
        XCTAssertTrue(controller.pasteStack.entries.isEmpty); XCTAssertFalse(controller.pasteStack.isActive)
        XCTAssertFalse(controller.privacy.allowsRecording)
        store.setRecognizedText(oldClip.id, fingerprint: oldClip.fingerprint, result: [])
        XCTAssertTrue(store.clips.isEmpty)
        let reopened = ClipStore(directory: directory)
        try await ready(reopened)
        XCTAssertTrue(reopened.clips.isEmpty); XCTAssertTrue(reopened.boards.isEmpty)
    }

    func testPolicyVersionRequiresFreshConsentAndPreservesOtherSettings() throws {
        let suite = "PrivacyTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("layout-unchanged", forKey: "unrelated")
        XCTAssertFalse(PrivacyPreferences(defaults: defaults).allowsRecording)
        let privacy = PrivacyPreferences(defaults: defaults)
        privacy.accept(); privacy.withdraw()
        XCTAssertEqual(defaults.string(forKey: "unrelated"), "layout-unchanged")
        XCTAssertNil(defaults.object(forKey: "privacy.acceptedAt"))
        XCTAssertFalse(privacy.allowsRecording)
    }
}
