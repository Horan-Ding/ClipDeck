import XCTest
import CloudKit
@testable import ClipDeck

final class CloudBuildIsolationTests: XCTestCase {
    func testNormalBuildKeepsExistingRegionAndLegacyMigrationDefaults() {
        for info: [String: Any] in [[:], ["XiaotieSandboxCandidate": false], ["XiaotieSandboxCandidate": "YES"]] {
            let options = CloudSyncOptions.applicationDefaults(info: info)
            XCTAssertEqual(options.zoneName, "XiaotieSync-v2")
            XCTAssertTrue(options.migrateLegacy)
            XCTAssertTrue(options.automaticallySync)
        }
    }
    func testSandboxCandidateUsesSeparateRegionAndNeverDrainsLegacyMirror() {
        let options = CloudSyncOptions.applicationDefaults(info: ["XiaotieSandboxCandidate": true])
        XCTAssertEqual(options.zoneName, "XiaotieSandbox-v1")
        XCTAssertFalse(options.migrateLegacy)
        XCTAssertTrue(options.automaticallySync)
        XCTAssertEqual(options.backgroundInterval, 30)
    }

    func testRecordFetchesStayInsideOwnedRegionAndRespectCallerExclusion() {
        let own = CKRecordZone.ID(zoneName: "owned", ownerName: CKCurrentUserDefaultName)
        let other = CKRecordZone.ID(zoneName: "normal", ownerName: CKCurrentUserDefaultName)
        var all = CKSyncEngine.FetchChangesOptions()
        all.prioritizedZoneIDs = [other]
        let owned = CloudFetchPolicy.recordOptions(all, ownedZone: own)
        XCTAssertTrue(owned.scope.contains(own)); XCTAssertFalse(owned.scope.contains(other))
        XCTAssertEqual(owned.prioritizedZoneIDs, [own])
        for scope in [CKSyncEngine.FetchChangesOptions.Scope.allExcluding([own]), .zoneIDs([other])] {
            let excluded = CloudFetchPolicy.recordOptions(CKSyncEngine.FetchChangesOptions(scope: scope), ownedZone: own)
            XCTAssertFalse(excluded.scope.contains(own)); XCTAssertFalse(excluded.scope.contains(other))
            XCTAssertTrue(excluded.prioritizedZoneIDs.isEmpty)
        }
    }
}
