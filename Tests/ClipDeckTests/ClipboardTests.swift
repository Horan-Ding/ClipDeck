import AppKit
import XCTest
@testable import ClipDeck

final class ClipboardTests: XCTestCase {
    private func board() -> NSPasteboard { NSPasteboard.withUniqueName() }

    func testRichContentRoundTripsWithoutLosingRepresentations() throws {
        let original = board()
        defer { original.releaseGlobally() }
        let item = NSPasteboardItem()
        item.setString("你好 clipboard", forType: .string)
        item.setData(Data("<b>你好 clipboard</b>".utf8), forType: .html)
        original.writeObjects([item])
        let capture = try XCTUnwrap(ClipboardCapture.read(original, source: nil))
        let destination = board()
        defer { destination.releaseGlobally() }
        XCTAssertTrue(ClipboardCapture.write(capture.payload, to: destination))
        XCTAssertEqual(destination.string(forType: .string), "你好 clipboard")
        XCTAssertEqual(destination.data(forType: .html), Data("<b>你好 clipboard</b>".utf8))
    }

    func testPNGIsPreservedAndGetsThumbnail() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 12,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let original = board()
        defer { original.releaseGlobally() }
        original.setData(png, forType: .png)
        let capture = try XCTUnwrap(ClipboardCapture.read(original, source: nil))
        XCTAssertEqual(capture.kind, .image)
        XCTAssertEqual(capture.imageWidth, 16)
        XCTAssertEqual(capture.imageHeight, 12)
        XCTAssertNotNil(capture.thumbnail)
        let destination = board()
        defer { destination.releaseGlobally() }
        XCTAssertTrue(ClipboardCapture.write(capture.payload, to: destination))
        XCTAssertEqual(destination.data(forType: .png), png)
    }

    func testPrivateMarkerOnAnyItemExcludesEntireCapture() {
        let pasteboard = board()
        defer { pasteboard.releaseGlobally() }
        let ordinary = NSPasteboardItem()
        ordinary.setString("This should not be stored", forType: .string)
        let concealed = NSPasteboardItem()
        concealed.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        pasteboard.writeObjects([ordinary, concealed])
        XCTAssertNil(ClipboardCapture.read(pasteboard, source: nil))
    }

    func testMultipleItemsRemainSeparate() throws {
        let pasteboard = board()
        defer { pasteboard.releaseGlobally() }
        let first = NSPasteboardItem()
        first.setString("file:///tmp/one.png", forType: .fileURL)
        let second = NSPasteboardItem()
        second.setString("file:///tmp/two.png", forType: .fileURL)
        pasteboard.writeObjects([first, second])
        let capture = try XCTUnwrap(ClipboardCapture.read(pasteboard, source: nil))
        XCTAssertEqual(capture.kind, .file)
        XCTAssertEqual(capture.payload.items.count, 2)
        let destination = board()
        defer { destination.releaseGlobally() }
        XCTAssertTrue(ClipboardCapture.write(capture.payload, to: destination))
        XCTAssertEqual(destination.pasteboardItems?.count, 2)
        XCTAssertEqual(destination.pasteboardItems?.last?.string(forType: .fileURL), "file:///tmp/two.png")
    }

    func testFingerprintIgnoresTypeOrderButNotItemBoundaries() {
        let text = PasteRepresentation(type: "text", data: Data("hello".utf8))
        let html = PasteRepresentation(type: "html", data: Data("<b>hello</b>".utf8))
        XCTAssertEqual(PastePayload(items: [[text, html]]).fingerprint, PastePayload(items: [[html, text]]).fingerprint)
        XCTAssertNotEqual(PastePayload(items: [[text, html]]).fingerprint, PastePayload(items: [[text], [html]]).fingerprint)
    }

    func testLinkAndColorClassificationDoesNotMisclassifyProse() {
        XCTAssertEqual(ContentRules.kind(text: "https://example.com/a", hasImage: false, hasFiles: false), .link)
        XCTAssertEqual(ContentRules.kind(text: "https://example.com/ and some text", hasImage: false, hasFiles: false), .text)
        XCTAssertEqual(ContentRules.kind(text: "#AABBCC", hasImage: false, hasFiles: false), .color)
        XCTAssertEqual(ContentRules.kind(text: "#not-a-color", hasImage: false, hasFiles: false), .text)
    }
}
