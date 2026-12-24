import Foundation
import Observation

@MainActor @Observable final class PrivacyPreferences {
    static let policyVersion = 1
    static let versionKey = "privacy.acceptedVersion"
    private let defaults: UserDefaults?
    private(set) var acceptedVersion: Int
    var allowsRecording: Bool { defaults == nil || acceptedVersion >= Self.policyVersion }

    // nil is reserved for isolated demos; normal installs always use persistent preferences.
    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        acceptedVersion = defaults?.integer(forKey: Self.versionKey) ?? 0
    }

    func accept() {
        acceptedVersion = Self.policyVersion
        defaults?.set(acceptedVersion, forKey: Self.versionKey)
        defaults?.set(Date(), forKey: "privacy.acceptedAt")
    }

    func withdraw() {
        acceptedVersion = 0
        defaults?.removeObject(forKey: Self.versionKey)
        defaults?.removeObject(forKey: "privacy.acceptedAt")
    }
}
