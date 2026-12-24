import XCTest
@testable import ClipDeck

@MainActor final class CloudSyncPreferencesTests: XCTestCase {
    func testSyncRequiresSeparatePersistentConsent() throws {
        let suite = "CloudSyncTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        PrivacyPreferences(defaults: defaults).accept()
        let preferences = CloudSyncPreferences(defaults: defaults)
        XCTAssertFalse(preferences.enabled, "Local recording consent must never opt into uploading history")
        preferences.setEnabled(true)
        XCTAssertTrue(CloudSyncPreferences(defaults: defaults).enabled)
        preferences.setEnabled(false)
        XCTAssertFalse(CloudSyncPreferences(defaults: defaults).enabled)
        XCTAssertTrue(PrivacyPreferences(defaults: defaults).allowsRecording)
        defaults.set(999, forKey: CloudSyncPreferences.consentKey)
        XCTAssertFalse(CloudSyncPreferences(defaults: defaults).enabled)
    }

    func testBuildConfigurationRejectsUnexpandedPlaceholders() {
        for value in ["", "$(ICLOUD_CONTAINER_IDENTIFIER)", "iCloud.REPLACE.example", "dev.clipdeck.local", "iCloud."] {
            XCTAssertFalse(CloudSyncPreferences.isConfigured(value))
        }
        XCTAssertTrue(CloudSyncPreferences.isConfigured("iCloud.dev.clipdeck.local"))
    }
}
