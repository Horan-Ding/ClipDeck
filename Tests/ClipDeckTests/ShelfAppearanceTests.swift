import AppKit
import XCTest
@testable import ClipDeck

final class ShelfAppearanceTests: XCTestCase {
    func testEdgePanelsFillScreenAndCenteredListRespectsMenuBar() {
        let screens = [NSRect(x: 0, y: 0, width: 2560, height: 1440),
                       NSRect(x: -1920, y: -900, width: 1920, height: 1080),
                       NSRect(x: 0, y: 0, width: 800, height: 480)]
        for screen in screens {
            let visible = NSRect(x: screen.minX, y: screen.minY + 60, width: screen.width, height: screen.height - 90)
            for mode in ShelfDisplayMode.allCases {
                for position in ShelfAppearance(displayMode: mode).availablePositions {
                    let value = ShelfAppearance(displayMode: mode, position: position)
                    let frame = ShelfLayout.frame(in: screen, visibleFrame: visible, appearance: value)
                    XCTAssertTrue(screen.contains(frame), "\(mode)/\(position)")
                    XCTAssertLessThanOrEqual(frame.maxY, visible.maxY - ShelfLayout.edgeInset)
                    switch position {
                    case .bottom: XCTAssertEqual(frame.minY, screen.minY + ShelfLayout.edgeInset)
                    case .top: XCTAssertEqual(frame.maxY, visible.maxY - ShelfLayout.edgeInset)
                    case .left: XCTAssertEqual(frame.minX, screen.minX + ShelfLayout.edgeInset)
                    case .right: XCTAssertEqual(frame.maxX, screen.maxX - ShelfLayout.edgeInset)
                    case .center:
                        XCTAssertEqual(frame.midX, screen.midX)
                        XCTAssertEqual(frame.midY, (screen.minY + visible.maxY) / 2)
                        XCTAssertLessThanOrEqual(frame.width, 760)
                    }
                    if position.isSide {
                        XCTAssertEqual(frame.minY, screen.minY + ShelfLayout.edgeInset)
                        XCTAssertEqual(frame.maxY, visible.maxY - ShelfLayout.edgeInset)
                    } else if position != .center {
                        XCTAssertEqual(frame.width, screen.width - 2 * ShelfLayout.edgeInset)
                    }
                }
            }
        }
    }

    func testEachPositionAnimatesCompletelyOutsideItsOwnScreen() {
        let screen = NSRect(x: -1920, y: -900, width: 1920, height: 1080)
        for position in ShelfPosition.allCases where position != .center {
            let resting = ShelfLayout.frame(in: screen, appearance: ShelfAppearance(position: position))
            let hidden = ShelfLayout.offscreenFrame(for: resting, screen: screen, position: position)
            XCTAssertFalse(hidden.intersects(screen))
            XCTAssertEqual(hidden.size, resting.size)
            switch position {
            case .bottom: XCTAssertLessThan(hidden.maxY, screen.minY)
            case .top: XCTAssertGreaterThan(hidden.minY, screen.maxY)
            case .left: XCTAssertLessThan(hidden.maxX, screen.minX)
            case .right: XCTAssertGreaterThan(hidden.minX, screen.maxX)
            case .center: XCTFail("Center uses a short fade transition")
            }
        }
    }

    func testAppearancePersistsAndInvalidValuesFallBackToCardsAtBottom() throws {
        let suite = "ClipDeck.AppearanceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(ShelfAppearance.load(from: defaults), .default)
        for mode in ShelfDisplayMode.allCases {
            for position in ShelfAppearance(displayMode: mode).availablePositions {
                let value = ShelfAppearance(displayMode: mode, position: position, glassStrength: 0.7)
                value.save(to: defaults)
                XCTAssertEqual(ShelfAppearance.load(from: defaults), value)
            }
        }
        defaults.set(Data("{\"displayMode\":\"unknown\",\"position\":\"bottom\"}".utf8), forKey: ShelfAppearance.storageKey)
        XCTAssertEqual(ShelfAppearance.load(from: defaults), .default)
    }

    func testOldPreferencesKeepLayoutAndGainDefaultGlassStrength() throws {
        let old = Data("{\"displayMode\":\"list\",\"position\":\"right\"}".utf8)
        let restored = try JSONDecoder().decode(ShelfAppearance.self, from: old)
        XCTAssertEqual(restored.displayMode, .list)
        XCTAssertEqual(restored.position, .right)
        XCTAssertEqual(restored.glassStrength, 1)
    }

    func testCenterIsAvailableOnlyForListsAndGlassDensityIsClamped() {
        XCTAssertFalse(ShelfAppearance.default.availablePositions.contains(.center))
        XCTAssertTrue(ShelfAppearance(displayMode: .list).availablePositions.contains(.center))
        XCTAssertEqual(ShelfAppearance(position: .center).position, .bottom)
        XCTAssertEqual(ShelfAppearance(displayMode: .list, position: .center).position, .center)
        XCTAssertEqual(ShelfAppearance(glassStrength: -1).glassStrength, 0)
        XCTAssertEqual(ShelfAppearance(glassStrength: 2).glassStrength, 1)
        XCTAssertEqual(ShelfAppearance(glassStrength: .nan).glassStrength, 1)
    }

    func testOldTransparencyValueMigratesToGlassDensityWithoutChangingLayout() throws {
        let data = Data("{\"displayMode\":\"list\",\"position\":\"center\",\"backgroundTransparency\":0.7}".utf8)
        let value = try JSONDecoder().decode(ShelfAppearance.self, from: data)
        XCTAssertEqual(value.position, .center)
        XCTAssertEqual(value.displayMode, .list)
        XCTAssertEqual(value.glassStrength, 0.3, accuracy: 0.0001)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        XCTAssertNotNil(encoded["glassStrength"])
        XCTAssertNil(encoded["backgroundTransparency"])
    }

    @MainActor func testShelfKeepsNativeBlurThroughoutDensityRange() throws {
        let foreground = NSView()
        let surface = ShelfMaterial.makeSurface(containing: foreground, strength: 0.45)
        var tintNearFormerBoundary: [CGFloat] = []
        for density in [0.0, 0.2499, 0.25, 0.2501, 0.45, 1.0] {
            ShelfMaterial.update(surface, strength: density)
            XCTAssertEqual(surface.alphaValue, 1)
            XCTAssertEqual(foreground.alphaValue, 1)
            let tintAlpha: CGFloat
            if #available(macOS 26.0, *) {
                let glass = try XCTUnwrap(surface as? NSGlassEffectView)
                XCTAssertEqual(glass.style, .clear)
                XCTAssertTrue(glass.contentView === foreground)
                XCTAssertFalse(ShelfBackdropPanel().canBecomeKey)
                tintAlpha = try XCTUnwrap(glass.tintColor).alphaComponent
            } else {
                let effect = try XCTUnwrap(surface as? NSVisualEffectView)
                let tint = try XCTUnwrap(effect.subviews.compactMap { $0 as? ShelfTintView }.first)
                XCTAssertEqual(effect.state, .active)
                XCTAssertEqual(effect.blendingMode, .behindWindow)
                XCTAssertTrue(foreground.superview === effect)
                XCTAssertLessThanOrEqual(tint.tintAlpha, 0.5)
                tintAlpha = tint.tintAlpha
            }
            if density == 0 { XCTAssertEqual(tintAlpha, 0) }
            if (0.2499...0.2501).contains(density) { tintNearFormerBoundary.append(tintAlpha) }
        }
        let first = try XCTUnwrap(tintNearFormerBoundary.first)
        let last = try XCTUnwrap(tintNearFormerBoundary.last)
        XCTAssertLessThan(last - first, 0.001)
        XCTAssertGreaterThan(last, first)
    }

    func testVerticalArrowsFollowListAndSidePanelOrientation() {
        for mode in ShelfDisplayMode.allCases {
            for position in ShelfPosition.allCases {
                let value = ShelfAppearance(displayMode: mode, position: position)
                let vertical = mode == .list || position.isSide
                XCTAssertEqual(value.navigationDirection(for: 125), vertical ? 1 : nil)
                XCTAssertEqual(value.navigationDirection(for: 126), vertical ? -1 : nil)
                XCTAssertEqual(value.navigationDirection(for: 123), -1)
                XCTAssertEqual(value.navigationDirection(for: 124), 1)
                XCTAssertNil(value.navigationDirection(for: 36))
            }
        }
    }

    @MainActor func testChangingAppearancePreservesQuerySelectionAndBoards() async throws {
        let app = AppController(demo: true)
        for _ in 0..<100 where !app.store.ready { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(app.store.ready)
        let ids = app.store.clips.map(\.id)
        let boards = app.store.boards.map(\.id)
        app.query = "developer"
        app.resetSelection()
        let selected = app.selectedID
        app.setShelfDisplayMode(.list)
        app.setShelfPosition(.right)
        app.setShelfGlassStrength(0.7)
        XCTAssertEqual(app.query, "developer")
        XCTAssertEqual(app.selectedID, selected)
        XCTAssertEqual(app.store.clips.map(\.id), ids)
        XCTAssertEqual(app.store.boards.map(\.id), boards)
        XCTAssertEqual(app.shelfAppearance, ShelfAppearance(displayMode: .list, position: .right, glassStrength: 0.7))
    }

    @MainActor func testListAndSideCardsRouteUpDownAndShiftSelectionWithoutSwitchingBoards() async throws {
        let app = AppController(demo: true)
        for _ in 0..<100 where !app.store.ready { try await Task.sleep(for: .milliseconds(20)) }
        let ids = app.visibleClips.map(\.id)
        XCTAssertGreaterThan(ids.count, 2)
        func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                          windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
        }
        for value in [ShelfAppearance(displayMode: .list), ShelfAppearance(position: .right)] {
            app.setShelfDisplayMode(value.displayMode)
            app.setShelfPosition(value.position)
            app.selection.reset(to: ids[0])
            XCTAssertTrue(app.handleKey(try key(125)))
            XCTAssertEqual(app.selectedID, ids[1])
            XCTAssertTrue(app.handleKey(try key(125, .shift)))
            XCTAssertEqual(app.selection.ids, [ids[1], ids[2]])
            XCTAssertEqual(app.filter, .history)
            app.searchFocused = true
            XCTAssertFalse(app.handleKey(try key(126)), "Search editor arrows must retain native behavior")
            app.searchFocused = false
        }
    }
}
