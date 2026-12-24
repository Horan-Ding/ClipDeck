import AppKit
import XCTest
@testable import ClipDeck

@MainActor
final class PasteStackAndSearchTests: XCTestCase {
    private func clip(_ text: String, at date: Date = .now) -> Clip {
        Clip(id: UUID().uuidString, fingerprint: text, kind: .text, text: text, sourceName: "Tests", sourceBundleID: "tests",
             createdAt: date, lastCopiedAt: date, byteCount: text.utf8.count, imageWidth: 0, imageHeight: 0,
             pinned: false, boardIDs: [])
    }
    private func payload(_ text: String) -> PastePayload {
        PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]])
    }
    func testStackIsFIFOIncludesDuplicateCopiesAndConsumesOnlyAfterSuccessfulWrite() {
        let stack = PasteStackState()
        stack.isActive = true
        for text in ["a", "b", "a"] { XCTAssertTrue(stack.append(clip(text), payload: payload(text))) }
        XCTAssertFalse(stack.consume { _ in false })
        XCTAssertEqual(stack.entries.count, 3)
        var outputs: [PastePayload] = []
        for _ in 0..<3 { XCTAssertTrue(stack.consume { outputs.append($0); return true }) }
        XCTAssertEqual(outputs, [payload("a"), payload("b"), payload("a")])
        XCTAssertTrue(stack.entries.isEmpty)
    }
    func testStackCanReverseAndRemoveAnItemWithoutChangingOtherItems() {
        let stack = PasteStackState(); stack.isActive = true
        for text in ["a", "b", "c"] { stack.append(clip(text), payload: payload(text)) }
        stack.remove(stack.entries[1].id)
        stack.reversed = true
        XCTAssertEqual(stack.next?.clip.text, "c")
        XCTAssertTrue(stack.consume { $0 == payload("c") })
        XCTAssertEqual(stack.next?.clip.text, "a")
    }
    func testSearchCombinesLabelOCRTypeApplicationDateAndDevice() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        var item = clip("content", at: now.addingTimeInterval(-86_400))
        item.label = "Research note"; item.recognizedText = "白板识别测试"; item.deviceName = "Office Mac"
        XCTAssertTrue(ContentRules.matches(item, query: "research"))
        XCTAssertTrue(ContentRules.matches(item, query: "识别"))
        var scope = SearchScope(kind: "text", application: "tests", device: "Office Mac", period: .week)
        XCTAssertTrue(scope.includes(item, now: now))
        scope.period = .today
        XCTAssertFalse(scope.includes(item, now: now))
        scope.period = .all; scope.device = "Other Mac"
        XCTAssertFalse(scope.includes(item, now: now))
    }
    func testImageRotationChangesPixelDimensionsAndCanBeRotatedBack() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 14, pixelsHigh: 8,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let rotated = try XCTUnwrap(ImageTools.rotated(png, clockwise: true))
        let thumbnail = try XCTUnwrap(ClipboardCapture.thumbnail(rotated))
        XCTAssertEqual(thumbnail.width, 8); XCTAssertEqual(thumbnail.height, 14)
        let restored = try XCTUnwrap(ImageTools.rotated(rotated, clockwise: false))
        let original = try XCTUnwrap(ClipboardCapture.thumbnail(restored))
        XCTAssertEqual(original.width, 14); XCTAssertEqual(original.height, 8)
    }

    func testVisionRecognizesTextInAGeneratedLocalImage() throws {
        let image = NSImage(size: NSSize(width: 800, height: 200))
        image.lockFocus()
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 800, height: 200).fill()
        ("CLIPDECK 2048" as NSString).draw(at: NSPoint(x: 40, y: 60), withAttributes: [
            .font: NSFont.systemFont(ofSize: 58, weight: .bold), .foregroundColor: NSColor.black
        ])
        image.unlockFocus()
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let regions = try ImageTools.recognize(png)
        XCTAssertTrue(regions.map(\.text).joined(separator: " ").contains("2048"))
        XCTAssertTrue(regions.allSatisfy { $0.x >= 0 && $0.y >= 0 && $0.width > 0 && $0.height > 0 })
    }

    func testShortcutDefaultsMatchTheRequestedNavigationAndCanRoundTrip() throws {
        let defaults = KeyboardBindings.defaults
        XCTAssertEqual(defaults.activate.caption, "⇧⌘V")
        XCTAssertEqual(defaults.previousBoard.caption, "⌘←")
        let captured = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option],
                                                     timestamp: 0, windowNumber: 0, context: nil, characters: "p",
                                                     charactersIgnoringModifiers: "p", isARepeat: false, keyCode: 35))
        var customized = defaults
        customized.activate = try XCTUnwrap(ShortcutBinding.captured(captured))
        XCTAssertTrue(customized.activate.matches(captured))
        XCTAssertFalse(customized.hasDuplicates)
        XCTAssertEqual(try JSONDecoder().decode(KeyboardBindings.self, from: JSONEncoder().encode(customized)), customized)
        customized.stack = customized.activate
        XCTAssertTrue(customized.hasDuplicates)
    }
}
