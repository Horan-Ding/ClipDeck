#if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
import XCTest
@testable import ClipDeck

@MainActor final class WebsiteLicenseTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testTrialExpiresAtSevenDaysAndCheckoutCanRestorePaidAccess() {
        let end = start.addingTimeInterval(7 * 86_400)
        var wall = start
        let model = DirectLicense(clock: CommerceClock(defaults: nil, wall: { wall }, uptime: { 0 }), uptime: { 0 })
        model.applyTrial(.init(started: start, latest: start))
        XCTAssertEqual(model.state, .trial(endsAt: end))
        wall = end.addingTimeInterval(-1)
        XCTAssertTrue(model.state.allowsPaidFeatures)
        wall = end
        XCTAssertEqual(model.state, .expired)
        model.setVerified(true)
        XCTAssertEqual(model.state, .purchased)
        model.invalidateAccount()
        XCTAssertEqual(model.state, .expired)
    }

    func testRestartAfterClockRollbackStillAdvancesFromStoredCheckpoint() throws {
        let latest = start.addingTimeInterval(6 * 86_400)
        let saved = try JSONEncoder().encode(DirectLicense.Trial(started: start, latest: latest))
        var uptime: TimeInterval = 10
        let revertedDate = start.addingTimeInterval(-30 * 86_400)
        let model = DirectLicense(clock: CommerceClock(defaults: nil, wall: { revertedDate }, uptime: { uptime }), uptime: { uptime })
        model.applyTrial(try JSONDecoder().decode(DirectLicense.Trial.self, from: saved))
        XCTAssertTrue(model.state.allowsPaidFeatures)
        uptime += 86_400
        XCTAssertEqual(model.state, .expired)
    }

    func testRedeemAcceptsPastedLowercaseCodeButRejectsMalformedInput() throws {
        let code = "XT-01234567-89ABCDEF-01234567-89ABCDEF"
        XCTAssertEqual(try DirectLicense.normalizedCode(" \n" + code.lowercased() + "\t"), code)
        XCTAssertThrowsError(try DirectLicense.normalizedCode(code + "X"))
        XCTAssertThrowsError(try DirectLicense.normalizedCode(code.replacingOccurrences(of: "A", with: "Ａ")))
    }
}
#endif
