import AppKit
import XCTest
@testable import ClipDeck

@MainActor
final class StoreTests: XCTestCase {
    private func ready(_ store: ClipStore) async throws {
        for _ in 0..<150 {
            if store.ready { return }
            if let error = store.errorMessage { XCTFail(error); return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Store did not become ready")
    }

    private func capture(_ text: String) -> CapturedClip {
        CapturedClip(payload: PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]]),
                     kind: .text, text: text, sourceName: "Test", sourceBundleID: "test")
    }

    func testRecopyDeduplicatesAndPreservesPinAndBoardMembership() async throws {
        let store = ClipStore(inMemory: true)
        try await ready(store)
        let id = try XCTUnwrap(store.insert(capture("first"), at: Date(timeIntervalSince1970: 1)))
        let boardID = try XCTUnwrap(store.addBoard(name: "灵感"))
        store.togglePin(try XCTUnwrap(store.clips.first))
        store.toggleBoard(try XCTUnwrap(store.clips.first), boardID: boardID)
        store.insert(capture("second"), at: Date(timeIntervalSince1970: 2))
        store.insert(capture("first"), at: Date(timeIntervalSince1970: 3))
        XCTAssertEqual(store.clips.count, 2)
        let first = try XCTUnwrap(store.clips.first)
        XCTAssertEqual(first.id, id)
        XCTAssertTrue(first.pinned)
        XCTAssertEqual(first.boardIDs, [boardID])
        XCTAssertEqual(first.lastCopiedAt, Date(timeIntervalSince1970: 3))
    }

    func testRetentionKeepsFavoritesAndOrganizedClips() async throws {
        let store = ClipStore(inMemory: true)
        try await ready(store)
        let old = Date(timeIntervalSince1970: 1)
        store.insert(capture("pinned"), at: old)
        store.togglePin(try XCTUnwrap(store.clips.first))
        store.insert(capture("organized"), at: old)
        let boardID = try XCTUnwrap(store.addBoard(name: "Keep"))
        store.toggleBoard(try XCTUnwrap(store.clips.first { $0.text == "organized" }), boardID: boardID)
        store.insert(capture("expire"), at: old)
        store.insert(capture("recent"), at: .now)
        store.purge(olderThan: Date(timeIntervalSince1970: 10))
        XCTAssertEqual(Set(store.clips.map(\.text)), ["pinned", "organized", "recent"])
    }

    func testRemovingBoardPreservesClipsAndClearsMembership() async throws {
        let store = ClipStore(inMemory: true)
        try await ready(store)
        store.insert(capture("keep me"))
        let boardID = try XCTUnwrap(store.addBoard(name: "Temporary"))
        store.toggleBoard(try XCTUnwrap(store.clips.first), boardID: boardID)
        store.removeBoard(try XCTUnwrap(store.boards.first))
        XCTAssertTrue(store.boards.isEmpty)
        XCTAssertEqual(store.clips.count, 1)
        XCTAssertFalse(try XCTUnwrap(store.clips.first).boardIDs.contains(boardID))
    }

    func testCrossDeviceDuplicateKeepsNewestCardAndBothDevicesCollections() async throws {
        let store = ClipStore(inMemory: true)
        try await ready(store)
        store.insert(capture("same content"))
        var first = try XCTUnwrap(store.clips.first)
        first.id = "device-a"
        first.lastCopiedAt = Date(timeIntervalSince1970: 1)
        first.pinned = true
        first.boardIDs = ["design"]
        var second = first
        second.id = "device-b"
        second.lastCopiedAt = Date(timeIntervalSince1970: 2)
        second.pinned = false
        second.boardIDs = ["work"]
        let folded = ClipStore.foldDuplicates([first, second])
        XCTAssertEqual(folded.count, 1)
        let visible = try XCTUnwrap(folded.first)
        XCTAssertEqual(visible.id, "device-b")
        XCTAssertTrue(visible.pinned)
        XCTAssertEqual(visible.boardIDs, ["design", "work"])
    }

    func testPayloadAndImageSurvivePersistentStoreReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipStore(directory: directory)
        try await ready(store)
        let expected = capture("persisted 原样恢复")
        store.insert(expected)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 10, pixelsHigh: 8,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let imagePayload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]])
        store.insert(CapturedClip(payload: imagePayload, kind: .image, text: "", thumbnail: png,
                                  sourceName: "Test", sourceBundleID: "test", imageWidth: 10, imageHeight: 8))
        let reopened = ClipStore(directory: directory)
        try await ready(reopened)
        XCTAssertEqual(reopened.clips.count, 2)
        let clip = try XCTUnwrap(reopened.clips.first { $0.kind == .text })
        XCTAssertEqual(reopened.payload(for: clip), expected.payload)
        let image = try XCTUnwrap(reopened.clips.first { $0.kind == .image })
        XCTAssertEqual(reopened.payload(for: image), imagePayload)
        XCTAssertEqual(image.thumbnail, png)
        reopened.delete(clip)
        reopened.delete(image)
        XCTAssertTrue(reopened.clips.isEmpty)
    }

    func testBoardRenameColorAndOrderingSurviveReopening() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipStore(directory: directory)
        try await ready(store)
        let firstID = try XCTUnwrap(store.addBoard(name: "First"))
        let secondID = try XCTUnwrap(store.addBoard(name: "Second"))
        let first = try XCTUnwrap(store.boards.first)
        store.updateBoard(first, name: "Renamed", colorIndex: 4)
        store.moveBoard(secondID, before: firstID)
        let reopened = ClipStore(directory: directory)
        try await ready(reopened)
        XCTAssertEqual(reopened.boards.map(\.id), [secondID, firstID])
        XCTAssertEqual(reopened.boards.last?.name, "Renamed")
        XCTAssertEqual(reopened.boards.last?.colorIndex, 4)
    }
}
