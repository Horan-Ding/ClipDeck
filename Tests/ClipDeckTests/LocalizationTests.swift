import Foundation
import XCTest
@testable import ClipDeck

final class LocalizationTests: XCTestCase {
    func testEnglishStringsLoadAndFormat() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let enDir = root.appendingPathComponent("Resources/en.lproj")
        guard let bundle = Bundle(url: enDir) else {
            XCTFail("Missing Resources/en.lproj bundle at \(enDir.path)")
            return
        }
        let previous = L10n.bundle
        L10n.bundle = bundle
        defer { L10n.bundle = previous }

        XCTAssertEqual(AppBrand.name, "Pastelet")
        XCTAssertEqual(ClipKind.text.title, "Text")
        XCTAssertEqual(ClipKind.image.title, "Images")
        XCTAssertEqual(ShelfDisplayMode.cards.title, "Cards")
        XCTAssertEqual(ShelfPosition.bottom.title, "Bottom")
        XCTAssertEqual(SearchScope.Period.week.title, "Last 7 Days")
        XCTAssertEqual(L10n.fmt("已复制 %lld 项", 3), "Copied 3 items")
        XCTAssertEqual(PrivacyPolicy.sections.first?.0, "Who Processes Your Information")
        XCTAssertEqual(PrivacyPolicy.sections.count, 10)
    }
}
