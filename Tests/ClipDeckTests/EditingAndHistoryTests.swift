import AppKit
import XCTest
@testable import ClipDeck

@MainActor
final class EditingAndHistoryTests: XCTestCase {
    private func store() async throws -> ClipStore {
        let store = ClipStore(inMemory: true)
        for _ in 0..<150 {
            if store.ready { return store }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw NSError(domain: "Tests", code: 1)
    }
    private func capture(_ text: String) -> CapturedClip {
        CapturedClip(payload: PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]]),
                     kind: .text, text: text, sourceName: "Tests", sourceBundleID: "tests")
    }

    func testUndoDeleteRestoresPayloadLabelAndCollectionAndRedoDeletesAgain() async throws {
        let store = try await store()
        store.insert(capture("original"))
        let board = try XCTUnwrap(store.addBoard(name: "Work"))
        store.rename(try XCTUnwrap(store.clips.first), label: "Important")
        store.setBoard(store.clips, boardID: board, included: true)
        let original = try XCTUnwrap(store.clips.first)
        let payload = store.payload(for: original)
        store.clearHistory()
        store.delete(original)
        XCTAssertTrue(store.clips.isEmpty)
        XCTAssertEqual(store.undoActionName, "删除内容")
        XCTAssertTrue(store.undo())
        let restored = try XCTUnwrap(store.clips.first)
        XCTAssertEqual(restored.id, original.id)
        XCTAssertEqual(restored.label, "Important")
        XCTAssertEqual(restored.boardIDs, [board])
        XCTAssertEqual(store.payload(for: restored), payload)
        XCTAssertTrue(store.redo())
        XCTAssertTrue(store.clips.isEmpty)
    }

    func testCapturingNewContentDoesNotReplaceTheUsersUndoAction() async throws {
        let store = try await store()
        store.insert(capture("one"))
        store.rename(try XCTUnwrap(store.clips.first), label: "My label")
        store.insert(capture("two"))
        XCTAssertEqual(store.undoActionName, "重命名内容")
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.clips.count, 2)
        XCTAssertTrue(store.clips.allSatisfy { $0.label.isEmpty })
        store.setPinned(store.clips, pinned: true)
        XCTAssertNil(store.redoActionName)
    }

    func testUndoBoardDeletionRestoresMembershipAndBoardMetadataTogether() async throws {
        let store = try await store()
        store.insert(capture("keep"))
        let id = try XCTUnwrap(store.addBoard(name: "Research"))
        store.setBoard(store.clips, boardID: id, included: true)
        store.clearHistory()
        store.removeBoard(try XCTUnwrap(store.boards.first))
        XCTAssertTrue(store.boards.isEmpty)
        XCTAssertTrue(store.clips.first?.boardIDs.isEmpty == true)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.boards.first?.id, id)
        XCTAssertEqual(store.clips.first?.boardIDs, [id])
    }

    func testManualCardsWithIdenticalContentKeepSeparateLabelsAndIndependentDeletion() async throws {
        let store = try await store()
        store.insert(capture("template"), userInitiated: true, label: "A")
        store.insert(capture("template"), userInitiated: true, label: "B")
        store.insert(capture("template"))
        XCTAssertEqual(store.clips.count, 3)
        XCTAssertEqual(Set(store.clips.map(\.label)), ["", "A", "B"])
        let card = try XCTUnwrap(store.clips.first { $0.label == "A" })
        store.delete(card)
        XCTAssertEqual(Set(store.clips.map(\.label)), ["", "B"])
    }

    func testRichEditingAndBatchCopyPreserveFontTraitsAndPlainText() throws {
        let bold = NSFontManager.shared.convert(NSFont.systemFont(ofSize: 14), toHaveTrait: .boldFontMask)
        let original = NSAttributedString(string: "Bold", attributes: [.font: bold, .foregroundColor: NSColor.red])
        let payload = try RichTextContent.payload(original)
        let decoded = RichTextContent.attributed(payload, fallback: "wrong")
        XCTAssertEqual(decoded.string, "Bold")
        let font = try XCTUnwrap(decoded.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
        let second = try RichTextContent.payload(NSAttributedString(string: "Second"))
        let joined = try XCTUnwrap(RichTextContent.joined([payload, second], texts: ["Bold", "Second"]))
        let combined = RichTextContent.attributed(joined, fallback: "wrong")
        XCTAssertEqual(combined.string, "Bold\nSecond")
        let firstFont = try XCTUnwrap(combined.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(NSFontManager.shared.traits(of: firstFont).contains(.boldFontMask))
    }

    func testEditedContentCanBeUndoneWithoutLosingItsOriginalIDOrPinboard() async throws {
        let store = try await store()
        store.insert(capture("before"))
        let board = try XCTUnwrap(store.addBoard(name: "Board"))
        store.setBoard(store.clips, boardID: board, included: true)
        let original = try XCTUnwrap(store.clips.first)
        XCTAssertTrue(store.replace(original, with: capture("after"), label: "Edited"))
        XCTAssertEqual(store.clips.first?.id, original.id)
        XCTAssertEqual(store.clips.first?.boardIDs, [board])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.clips.first?.text, "before")
        XCTAssertEqual(store.clips.first?.label, "")
        XCTAssertEqual(store.clips.first?.boardIDs, [board])
    }

    func testManualOrderingAndUndoUseBoardOrderInsteadOfCopyTime() async throws {
        let store = try await store()
        for text in ["a", "b", "c"] { store.insert(capture(text)) }
        let id = try XCTUnwrap(store.addBoard(name: "Ordered"))
        store.setBoard(store.clips, boardID: id, included: true)
        let original = store.orderedClips(in: id)
        let last = try XCTUnwrap(original.last)
        let first = try XCTUnwrap(original.first)
        store.moveClips([last.id], before: first.id, in: id)
        XCTAssertEqual(store.orderedClips(in: id).map(\.id), [last.id] + original.dropLast().map(\.id))
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.orderedClips(in: id).map(\.id), original.map(\.id))
    }

    func testSavedHTMLBulletListPreviewUsesMarkersMissingFromPlainText() throws {
        let original = NSAttributedString(string: "示例条目")
        let rtf = try original.data(from: NSRange(location: 0, length: original.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let plain = PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("示例条目".utf8))
        let html = PasteRepresentation(type: NSPasteboard.PasteboardType.html.rawValue,
                                       data: Data("<html><body><ul><li>示例条目</li><li>第二项</li></ul></body></html>".utf8))
        let payload = PastePayload(items: [[
            PasteRepresentation(type: NSPasteboard.PasteboardType.rtf.rawValue, data: rtf), plain, html
        ]])
        XCTAssertEqual(RichTextContent.listPreview(payload), "• 示例条目\n• 第二项")
        XCTAssertNil(RichTextContent.listPreview(PastePayload(items: [[plain]])))
        let ordered = PasteRepresentation(type: NSPasteboard.PasteboardType.html.rawValue,
                                          data: Data("<ol><li>示例条目</li></ol>".utf8))
        XCTAssertNil(RichTextContent.listPreview(PastePayload(items: [[ordered]])))
    }

    func testHTMLImporterDropsEmbeddedResourcesBeforeImport() {
        let html = Data("<p style='font-weight:bold'>Hello</p><img src='https://example.invalid/private'><script>bad()</script>".utf8)
        let local = String(decoding: RichTextContent.localHTML(html), as: UTF8.self)
        XCTAssertTrue(local.contains("Hello"))
        XCTAssertTrue(local.contains("font-weight:bold"))
        XCTAssertFalse(local.contains("example.invalid"))
        XCTAssertFalse(local.contains("bad()"))
    }

    func testPlainTextCopyUsesTheFullPayloadInsteadOfTheSearchPreviewPrefix() {
        let complete = String(repeating: "long text ", count: 25_000)
        let payload = capture(complete).payload
        XCTAssertEqual(ClipboardCapture.plainText(in: payload, fallback: String(complete.prefix(200_000))), complete)
    }

    func testMovingToAnotherPinboardUsesSingleMembershipAndUndoRestoresIt() async throws {
        let store = try await store()
        store.insert(capture("move"))
        let first = try XCTUnwrap(store.addBoard(name: "First"))
        let second = try XCTUnwrap(store.addBoard(name: "Second"))
        store.setBoard(store.clips, boardID: first, included: true)
        store.setBoard(store.clips, boardID: second, included: true)
        XCTAssertEqual(store.clips.first?.boardIDs, [second])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.clips.first?.boardIDs, [first])
    }

    func testDeletingBoardContentsIsOneUndoableOperation() async throws {
        let store = try await store()
        store.insert(capture("inside"))
        let boardID = try XCTUnwrap(store.addBoard(name: "Temporary"))
        store.setBoard(store.clips, boardID: boardID, included: true)
        store.insert(capture("outside"))
        store.removeBoard(try XCTUnwrap(store.boards.first), includingContents: true)
        XCTAssertEqual(store.clips.map(\.text), ["outside"])
        XCTAssertTrue(store.boards.isEmpty)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(Set(store.clips.map(\.text)), ["inside", "outside"])
        XCTAssertEqual(store.boards.first?.id, boardID)
    }

    func testHTMLOnlyContentKeepsLocalCSSFormattingInTheEditor() throws {
        let html = Data("<html><head><style>.strong { font-weight: bold; }</style></head><body><p class='strong'>Formatted</p></body></html>".utf8)
        let payload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.html.rawValue, data: html)]])
        let text = RichTextContent.attributed(payload, fallback: "fallback")
        XCTAssertTrue(text.string.contains("Formatted"))
        let font = try XCTUnwrap(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
    }
}
