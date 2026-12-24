import AppKit
import XCTest
@testable import ClipDeck

@MainActor
final class InteractionTests: XCTestCase {
    func testShelfUsesPhysicalScreenBottomWithInsetOnEveryDisplay() {
        let screens = [
            NSRect(x: 0, y: 0, width: 2560, height: 1440),
            NSRect(x: -1920, y: -900, width: 1920, height: 850), // secondary display
            NSRect(x: 0, y: 40, width: 800, height: 250)
        ]
        for screen in screens {
            let frame = ShelfLayout.frame(in: screen)
            XCTAssertTrue(screen.contains(frame))
            XCTAssertEqual(frame.minY, screen.minY + 8)
            XCTAssertEqual(frame.midX, screen.midX)
            XCTAssertEqual(frame.width, screen.width - 16)
            XCTAssertEqual(frame.height, min(372, screen.height - 16))
        }
    }

    func testShelfOverlaysDockButLeavesContextMenusAboveIt() {
        let screen = NSRect(x: 0, y: 0, width: 2560, height: 1440)
        let dock = NSRect(x: 0, y: 0, width: 2560, height: 70)
        XCTAssertTrue(ShelfLayout.frame(in: screen).intersects(dock))
        XCTAssertGreaterThan(ShelfLayout.windowLevel.rawValue, Int(CGWindowLevelForKey(.dockWindow)))
        XCTAssertLessThan(ShelfLayout.windowLevel.rawValue, NSWindow.Level.popUpMenu.rawValue)
    }

    func testShelfAnimationStartsAndEndsCompletelyBelowItsOwnDisplay() {
        for screen in [NSRect(x: 0, y: 0, width: 2560, height: 1440),
                       NSRect(x: -1920, y: -900, width: 1920, height: 850)] {
            let resting = ShelfLayout.frame(in: screen)
            let hidden = ShelfLayout.offscreenFrame(for: resting, screen: screen)
            XCTAssertLessThan(hidden.maxY, screen.minY)
            XCTAssertFalse(hidden.intersects(screen))
            XCTAssertEqual(hidden.minX, resting.minX)
            XCTAssertEqual(hidden.size, resting.size)
        }
    }

    func testReopeningDuringDismissalIgnoresBothObsoleteCompletions() throws {
        var transition = ShelfTransition()
        let firstShow = transition.show()
        let dismissal = try XCTUnwrap(transition.hide())
        let reopened = transition.show()
        XCTAssertFalse(transition.finishShowing(firstShow))
        XCTAssertFalse(transition.finishHiding(dismissal), "An old dismissal must not close the reopened panel or deliver its paste")
        XCTAssertEqual(transition.phase, .showing)
        XCTAssertTrue(transition.finishShowing(reopened))
        XCTAssertEqual(transition.phase, .visible)
    }

    func testClosingDuringEntryAndRepeatedDismissalFinishOnlyOnce() throws {
        var transition = ShelfTransition()
        XCTAssertNil(transition.hide())
        let showing = transition.show()
        let hiding = try XCTUnwrap(transition.hide())
        XCTAssertNil(transition.hide(), "Late deactivation must not restart the dismissal")
        XCTAssertFalse(transition.finishShowing(showing))
        XCTAssertTrue(transition.finishHiding(hiding))
        XCTAssertEqual(transition.phase, .hidden)
        XCTAssertFalse(transition.finishHiding(hiding))
        let next = transition.show()
        XCTAssertTrue(transition.finishShowing(next))
    }

    private func controller() async throws -> AppController {
        let controller = AppController(demo: true)
        for _ in 0..<150 {
            if controller.store.ready {
                controller.resetSelection()
                return controller
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw NSError(domain: "InteractionTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Demo store did not load"])
    }

    private func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], text: String = "") throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                      timestamp: 0, windowNumber: 0, context: nil, characters: text,
                                      charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }

    func testCommandArrowsNavigateEveryVisibleTabEvenFromSearchField() async throws {
        let app = try await controller()
        app.searchFocused = true
        app.query = "design"
        XCTAssertTrue(app.handleKey(try key(124, .command)))
        XCTAssertEqual(app.filter, .favorites)
        XCTAssertEqual(app.query, "")
        XCTAssertFalse(app.searchFocused)
        for expected in app.tabs.dropFirst(2) {
            XCTAssertTrue(app.handleKey(try key(124, .command)))
            XCTAssertEqual(app.filter, expected)
        }
        let last = app.filter
        app.handleKey(try key(124, .command))
        XCTAssertEqual(app.filter, last, "The last tab must not jump back to history")
        for expected in app.tabs.dropLast().reversed() {
            app.handleKey(try key(123, .command))
            XCTAssertEqual(app.filter, expected)
        }
        app.handleKey(try key(123, .command))
        XCTAssertEqual(app.filter, .history)
    }

    func testCommandArrowsDoNotAdvanceTheCardAndPlainArrowsDo() async throws {
        let app = try await controller()
        let ids = app.visibleClips.map(\.id)
        app.handleKey(try key(124))
        XCTAssertEqual(app.selectedID, ids[1])
        app.handleKey(try key(125, .command))
        XCTAssertEqual(app.selectedID, ids.last)
        app.handleKey(try key(126, .command))
        XCTAssertEqual(app.selectedID, ids.first)
        app.handleKey(try key(124, .command))
        XCTAssertEqual(app.filter, .favorites)
        XCTAssertEqual(app.selectedID, app.visibleClips.first?.id)
    }

    func testRangeSelectionCanExtendShrinkAndToggleWithoutLosingAnchor() {
        var selection = ShelfSelection()
        let ids = ["a", "b", "c", "d"]
        selection.reset(to: "b")
        selection.move(in: ids, direction: 1, extending: true)
        selection.move(in: ids, direction: 1, extending: true)
        XCTAssertEqual(selection.ids, ["b", "c", "d"])
        selection.move(in: ids, direction: -1, extending: true)
        XCTAssertEqual(selection.ids, ["b", "c"])
        selection.move(in: ids, direction: -1, extending: true)
        XCTAssertEqual(selection.ids, ["b"])
        selection.choose("d", in: ids, toggling: true)
        XCTAssertEqual(selection.ids, ["b", "d"])
        selection.reconcile(with: ["a", "b", "c"])
        XCTAssertEqual(selection.ids, ["b"])
        XCTAssertEqual(selection.focusedID, "b")
    }

    func testSelectAllOnlySelectsVisibleResultsAndSearchFindsOtherBoards() async throws {
        let app = try await controller()
        app.switchFilter(.images)
        app.handleKey(try key(0, .command, text: "a"))
        XCTAssertEqual(app.selectedClips.count, 1)
        app.query = "developer.apple.com"
        app.resetSelection()
        XCTAssertEqual(app.visibleClips.map(\.kind), [.link], "Search must include results outside the current image tab")
        app.handleKey(try key(0, .command, text: "a"))
        XCTAssertEqual(app.selectedClips.map(\.kind), [.link])
    }

    func testSearchReturnFirstMovesFocusAndTabMovesItBackWithoutLosingQuery() async throws {
        let app = try await controller()
        app.query = "design"
        app.searchFocused = true
        app.resetSelection()
        app.handleKey(try key(36))
        XCTAssertFalse(app.searchFocused)
        XCTAssertEqual(app.query, "design")
        app.handleKey(try key(48))
        XCTAssertTrue(app.searchFocused)
        app.handleKey(try key(53))
        XCTAssertFalse(app.searchFocused)
        XCTAssertEqual(app.query, "")
    }

    func testSearchTextEditingKeepsNativeArrowAndSelectAllBehavior() async throws {
        let app = try await controller()
        app.searchFocused = true
        let original = app.selectedID
        XCTAssertFalse(app.handleKey(try key(124)))
        XCTAssertFalse(app.handleKey(try key(0, .command, text: "a")))
        XCTAssertEqual(app.selectedID, original)
        app.searchFocused = false
        XCTAssertFalse(app.handleKey(try key(126, [], text: "\u{F700}")))
        XCTAssertEqual(app.query, "", "Function key characters must never become a search query")
    }

    func testBatchCopyJoinsTextAndKeepsMixedImageDataSeparate() async throws {
        let app = try await controller()
        let clips = app.store.clips.filter { $0.kind == .text }
        let payloads = try clips.map { try XCTUnwrap(app.store.payload(for: $0)) }
        let joined = try XCTUnwrap(ClipboardCapture.selectionPayload(clips: clips, payloads: payloads, plainText: false))
        XCTAssertEqual(joined.items.count, 1)
        XCTAssertEqual(String(data: try XCTUnwrap(joined.items.first?.first?.data), encoding: .utf8), clips.map(\.text).joined(separator: "\n"))
        let mixed = Array(app.store.clips.prefix(2))
        let originals = try mixed.map { try XCTUnwrap(app.store.payload(for: $0)) }
        let combined = try XCTUnwrap(ClipboardCapture.selectionPayload(clips: mixed, payloads: originals, plainText: false))
        XCTAssertEqual(combined.items, originals.flatMap(\.items))
        XCTAssertNil(ClipboardCapture.selectionPayload(clips: mixed, payloads: originals, plainText: true))
    }

    func testBatchDeleteKeepsOtherCardsAndBoardMetadata() async throws {
        let app = try await controller()
        let remaining = app.store.clips.dropFirst(2).map(\.id)
        app.selection.reset(to: app.store.clips[0].id)
        app.selection.move(in: app.visibleClips.map(\.id), direction: 1, extending: true)
        app.deleteSelection()
        XCTAssertEqual(app.store.clips.map(\.id), remaining)
        XCTAssertEqual(app.store.boards.count, 3)
        XCTAssertEqual(app.selectedID, remaining.first)
    }

    func testDraggingSelectedCardsTransfersAllIDsAndPreservesImageRepresentation() async throws {
        let app = try await controller()
        let clips = Array(app.visibleClips.prefix(2))
        app.selection.reset(to: clips[0].id)
        app.selection.move(in: app.visibleClips.map(\.id), direction: 1, extending: true)
        let provider = app.dragProvider(for: clips[0])
        XCTAssertTrue(provider.hasItemConformingToTypeIdentifier(NSPasteboard.PasteboardType.png.rawValue))
        let board = try XCTUnwrap(app.store.boards.last)
        XCTAssertTrue(app.acceptDrop([provider], on: board))
        for _ in 0..<100 {
            if app.store.clips.filter({ $0.boardIDs.contains(board.id) }).count == 2 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(Set(app.store.clips.filter { $0.boardIDs.contains(board.id) }.map(\.id)), Set(clips.map(\.id)))
    }

    func testDraggingPinboardReordersTabsWithoutChangingItsIdentityOrMembership() async throws {
        let app = try await controller()
        let original = app.store.boards
        let source = try XCTUnwrap(original.last)
        let target = try XCTUnwrap(original.first)
        XCTAssertTrue(app.acceptDrop([app.boardDragProvider(source)], on: target))
        for _ in 0..<100 {
            if app.store.boards.first?.id == source.id { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(app.store.boards.map(\.id), [source.id] + original.dropLast().map(\.id))
        XCTAssertEqual(Set(app.store.boards.map(\.name)), Set(original.map(\.name)))
    }
}
