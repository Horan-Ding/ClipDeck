import Foundation
import Observation

@MainActor @Observable final class CloudSyncPreferences {
    static let consentKey = "cloudSync.consentVersion"
    static let consentVersion = 1
    static let scopeKey = "cloudSync.consentScope.v1"
    private let defaults: UserDefaults?
    private let identity: CloudSyncIdentity?
    private(set) var enabled: Bool

    init(defaults: UserDefaults? = .standard, identity: CloudSyncIdentity? = .application()) {
        self.defaults = defaults
        self.identity = identity
        let accepted = defaults?.integer(forKey: Self.consentKey) == Self.consentVersion
        if let identity {
            let previous = defaults?.string(forKey: Self.scopeKey)
            let legacy = accepted && previous == nil && identity.environment == .development
            enabled = accepted && (previous == identity.consentKey || legacy)
            if legacy { defaults?.set(identity.consentKey, forKey: Self.scopeKey) }
        } else { enabled = accepted }
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        if value {
            defaults?.set(Self.consentVersion, forKey: Self.consentKey)
            if let identity { defaults?.set(identity.consentKey, forKey: Self.scopeKey) }
        } else {
            defaults?.removeObject(forKey: Self.consentKey)
            defaults?.removeObject(forKey: Self.scopeKey)
        }
    }

    nonisolated static func isConfigured(_ identifier: String) -> Bool {
        identifier.hasPrefix("iCloud.") && identifier.count > 7 && !identifier.contains("REPLACE") && !identifier.contains("$(")
    }
}
