import AppKit
import XCTest
@testable import ClipDeck

@MainActor final class CopyRecencyTests: XCTestCase {
    private func ready(_ store: ClipStore) async throws {
        for _ in 0..<150 where !store.ready { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(store.ready)
    }
    private func capture(_ text: String) -> CapturedClip {
        CapturedClip(payload: PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]]),
                     kind: .text, text: text, sourceName: "Test", sourceBundleID: "test")
    }
    private func imageCapture() throws -> CapturedClip {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        return CapturedClip(payload: PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]]),
                            kind: .image, text: "", thumbnail: png, sourceName: "Test", sourceBundleID: "test", imageWidth: 8, imageHeight: 8)
    }

    func testCopyMovesExistingImageToFrontAndPersistsItsIdentityAndMetadata() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipStore(directory: directory)
        try await ready(store)
        let original = try imageCapture()
        let id = try XCTUnwrap(store.insert(original, at: Date(timeIntervalSince1970: 1)))
        var image = try XCTUnwrap(store.clips.first)
        store.togglePin(image)
        let board = try XCTUnwrap(store.addBoard(name: "Keep"))
        store.toggleBoard(image, boardID: board)
        store.rename(image, label: "My image")
        image = try XCTUnwrap(store.clips.first)
        store.insert(capture("newer"), at: Date(timeIntervalSince1970: 10))
        let controller = AppController(demo: true, store: store)
        controller.choose(image)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(controller.copy(image, to: pasteboard))
        let first = try XCTUnwrap(store.clips.first)
        XCTAssertEqual(first.id, id)
        XCTAssertEqual(first.fingerprint, image.fingerprint)
        XCTAssertEqual(first.createdAt, image.createdAt)
        XCTAssertEqual(first.thumbnail, image.thumbnail)
        XCTAssertTrue(first.pinned); XCTAssertEqual(first.boardIDs, [board]); XCTAssertEqual(first.label, "My image")
        XCTAssertEqual(store.payload(for: first), original.payload)
        XCTAssertEqual(ClipboardCapture.read(pasteboard, source: nil)?.payload, original.payload)
        XCTAssertEqual(store.clips.count, 2)
        XCTAssertEqual(controller.selectedID, id)
        XCTAssertEqual(controller.lastCopiedClipID, id)
        let reopened = ClipStore(directory: directory)
        try await ready(reopened)
        XCTAssertEqual(reopened.clips.first?.id, id)
        XCTAssertEqual(reopened.payload(for: try XCTUnwrap(reopened.clips.first)), original.payload)
        try reopened.close()
        try store.close()
    }

    func testCopyAndDismissKeepsOrderUntilShelfHasClosed() async throws {
        let store = ClipStore(inMemory: true)
        try await ready(store)
        for text in ["first", "second", "newest"] { _ = store.insert(capture(text)) }
        let controller = AppController(demo: true, store: store)
        let original = store.clips
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        for selectedCount in [1, 2] {
            let before = store.clips.map(\.id)
            let selected = Array(original.suffix(selectedCount).reversed())
            let revision = controller.copyScrollRevision
            var beganDismissal = false
            // Hold the shelf open during the asynchronous focus and dismissal handoff.
            XCTAssertTrue(controller.copySelection(selected, dismiss: true, to: pasteboard) {
                beganDismissal = true
                XCTAssertEqual(store.clips.map(\.id), before)
                XCTAssertEqual(controller.copyScrollRevision, revision)
            })
            XCTAssertTrue(beganDismissal)
            XCTAssertEqual(store.clips.map(\.id), before)
            XCTAssertTrue(pasteboard.string(forType: .string)?.contains("first") == true)

            controller.hideShelf(restoreFocus: false)
            XCTAssertEqual(Array(store.clips.prefix(selectedCount)).map(\.id), selected.map(\.id))
            XCTAssertEqual(controller.copyScrollRevision, revision + 1)
        }
    }

    func testPlainTextCopyKeepsManualTwinAndFailedCopyDoesNotReorder() async throws {
        let store = ClipStore(inMemory: true)
        try await ready(store)
        let id = try XCTUnwrap(store.insert(capture("same"), at: Date(timeIntervalSince1970: 1), userInitiated: true))
        let manual = try XCTUnwrap(store.clips.first)
        store.insert(capture("same"), at: Date(timeIntervalSince1970: 2))
        let captured = try XCTUnwrap(store.clips.first)
        let controller = AppController(demo: true, store: store)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(controller.copy(manual, plainText: true, to: pasteboard))
        XCTAssertEqual(store.clips.first?.id, id)
        XCTAssertEqual(store.clips.count, 2)
        XCTAssertEqual(store.clips.first { $0.id == captured.id }?.lastCopiedAt, captured.lastCopiedAt)
        XCTAssertEqual(pasteboard.string(forType: .string), "same")
        let imageID = try XCTUnwrap(store.insert(try imageCapture()))
        let image = try XCTUnwrap(store.clips.first { $0.id == imageID })
        let before = store.clips.map { ($0.id, $0.lastCopiedAt) }
        XCTAssertFalse(controller.copy(image, plainText: true, to: pasteboard))
        XCTAssertEqual(store.clips.map(\.id), before.map(\.0))
        XCTAssertEqual(store.clips.map(\.lastCopiedAt), before.map(\.1))
        store.delete(manual)
        let afterDelete = store.clips.map(\.id)
        XCTAssertFalse(controller.copy(manual, to: pasteboard))
        XCTAssertEqual(store.clips.map(\.id), afterDelete, "Copying a stale card must not resurrect a deleted record")
    }

    func testBatchMovesRecordsInClipboardOrderWithoutChangingBoardOrder() async throws {
        let store = ClipStore(inMemory: true)
        try await ready(store)
        let a = try XCTUnwrap(store.insert(capture("first"), at: Date(timeIntervalSince1970: 1)))
        let b = try XCTUnwrap(store.insert(capture("second"), at: Date(timeIntervalSince1970: 2)))
        let board = try XCTUnwrap(store.addBoard(name: "Fixed order"))
        let first = try XCTUnwrap(store.clips.first { $0.id == a })
        let second = try XCTUnwrap(store.clips.first { $0.id == b })
        store.setBoard([second, first], boardID: board, included: true)
        let boardOrder = store.orderedClips(in: board).map(\.id)
        store.insert(capture("newest"), at: Date(timeIntervalSince1970: 3))
        let controller = AppController(demo: true, store: store)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(controller.copySelection([first, second], to: pasteboard))
        XCTAssertEqual(Array(store.clips.prefix(2).map(\.id)), [a,b])
        XCTAssertEqual(store.clips.count, 3)
        XCTAssertEqual(store.orderedClips(in: board).map(\.id), boardOrder)
    }

    func testRecopyPreservesCanonicalIDWhenMultipleStoresCreatedDuplicates() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let firstStore = ClipStore(directory: directory)
        let secondStore = ClipStore(directory: directory)
        try await ready(firstStore); try await ready(secondStore)
        let content = capture("same content from two devices")
        // Both contexts loaded before either insert, matching concurrent/offline creation.
        let firstID = try XCTUnwrap(firstStore.insert(content, at: Date(timeIntervalSince1970: 1)))
        let secondID = try XCTUnwrap(secondStore.insert(content, at: Date(timeIntervalSince1970: 2)))
        XCTAssertNotEqual(firstID, secondID)
        let canonical = max(firstID, secondID)
        if canonical == firstID { firstStore.insert(content, at: Date(timeIntervalSince1970: 3)) }
        firstStore.reload()
        let original = try XCTUnwrap(firstStore.clips.first)
        XCTAssertEqual(original.id, canonical)
        let controller = AppController(demo: true, store: firstStore)
        controller.choose(original)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(controller.copy(original, to: pasteboard))
        XCTAssertEqual(firstStore.clips.count, 1)
        XCTAssertEqual(firstStore.clips.first?.id, canonical)
        XCTAssertEqual(controller.selectedID, canonical)
        XCTAssertEqual(firstStore.payload(for: original), content.payload)
        try secondStore.close()
        try firstStore.close()
    }

    func testStackAndImageTextCopiesPromoteTheOriginalRecords() async throws {
        let store = ClipStore(inMemory: true)
        try await ready(store)
        let imageID = try XCTUnwrap(store.insert(try imageCapture(), at: Date(timeIntervalSince1970: 1)))
        let textID = try XCTUnwrap(store.insert(capture("stack item"), at: Date(timeIntervalSince1970: 2)))
        store.insert(capture("latest"), at: Date(timeIntervalSince1970: 3))
        let controller = AppController(demo: true, store: store)
        let text = try XCTUnwrap(store.clips.first { $0.id == textID })
        controller.pasteStack.isActive = true
        XCTAssertTrue(controller.pasteStack.append(text, payload: try XCTUnwrap(store.payload(for: text))))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(controller.consumeStack(to: pasteboard))
        XCTAssertEqual(store.clips.first?.id, textID)
        XCTAssertTrue(controller.pasteStack.entries.isEmpty)
        var image = try XCTUnwrap(store.clips.first { $0.id == imageID })
        let payload = store.payload(for: image)
        image.recognizedText = "recognized image text"
        controller.copyImageText(image, to: pasteboard)
        XCTAssertEqual(store.clips.first?.id, imageID)
        XCTAssertEqual(pasteboard.string(forType: .string), "recognized image text")
        XCTAssertEqual(store.payload(for: image), payload)
        XCTAssertEqual(store.clips.count, 3)
    }
}
