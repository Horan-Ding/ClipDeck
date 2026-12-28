#if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
import CloudKit
import Foundation
import Security

@MainActor final class DirectLicense {
    struct Trial: Codable {
        let started: Date
        var latest: Date
    }

    private struct Reply: Decodable {
        let active: Bool?
        let error: String?
    }

    private struct Request: Encodable {
        let icloudToken: String
        let code: String?
    }

    enum Problem: LocalizedError {
        case configuration, keychain, account, rejected(String)

        var errorDescription: String? {
            switch self {
            case .configuration: L10n.tr("当前版本未配置授权服务。")
            case .keychain: L10n.tr("无法保存试用状态。请检查钥匙串，或恢复已购授权。")
            case .account: L10n.tr("请在系统设置登录 iCloud，确认账号后重试。")
            case .rejected("invalid_code"): L10n.tr("兑换码无效，请核对后重试。")
            case .rejected("bound_to_another_account"): L10n.tr("该兑换码已绑定到另一个 iCloud 账号。")
            case .rejected("revoked"): L10n.tr("该兑换码已撤销。")
            case .rejected("identity_unverified"): L10n.tr("Apple 暂时无法验证 iCloud 账号，请重试。")
            case .rejected: L10n.tr("暂时无法检查授权，请稍后重试。")
            }
        }
    }

    static let trialDuration: TimeInterval = 7 * 86_400

    private let configuration: [String: Any]
    private let clock: CommerceClock
    private let uptime: () -> TimeInterval
    private let keychain: [String: Any] = {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: "v1"]
        #if DIRECT_LICENSE_CANDIDATE
        query[kSecAttrService as String] = "dev.clipdeck.direct.licensepreview.trial"
        #else
        query[kSecAttrService as String] = "dev.clipdeck.direct.trial"
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }()
    private var trial: Trial?
    private var verifiedUntil: TimeInterval = 0

    init(configuration: [String: Any] = Bundle.main.infoDictionary ?? [:], clock: CommerceClock? = nil,
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.configuration = configuration
        self.clock = clock ?? CommerceClock(defaults: nil, uptime: uptime)
        self.uptime = uptime
    }

    var state: CommerceState {
        if uptime() < verifiedUntil { return .purchased }
        guard let trial else { return .unavailable }
        let end = trial.started.addingTimeInterval(Self.trialDuration)
        return clock.now() < end ? .trial(endsAt: end) : .expired
    }

    func applyTrial(_ trial: Trial) {
        self.trial = trial
        clock.advance(to: trial.latest)
    }

    func startTrial() throws {
        var query = keychain
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &item)
        switch result {
        case errSecSuccess:
            guard let data = item as? Data, let saved = try? JSONDecoder().decode(Trial.self, from: data) else { throw Problem.keychain }
            guard saved.latest >= saved.started else { throw Problem.keychain }
            applyTrial(saved)
        case errSecItemNotFound:
            let date = clock.now()
            let value = Trial(started: date, latest: date)
            var attributes = keychain
            #if !DIRECT_LICENSE_CANDIDATE
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            #endif
            attributes[kSecValueData as String] = try JSONEncoder().encode(value)
            let status = SecItemAdd(attributes as CFDictionary, nil)
            if status == errSecDuplicateItem { return try startTrial() }
            guard status == errSecSuccess else { throw Problem.keychain }
            applyTrial(value)
        default:
            throw Problem.keychain
        }
    }

    func checkpoint() {
        let now = clock.now()
        guard var trial, now > trial.latest else { return }
        trial.latest = now
        self.trial = trial
        if let data = try? JSONEncoder().encode(trial) {
            _ = SecItemUpdate(keychain as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
    }

    func invalidateAccount() { verifiedUntil = 0 }

    func verify(code: String?) async throws -> Bool {
        guard let containerID = configuration["XiaotieLicenseContainer"] as? String, containerID.hasPrefix("iCloud."),
              let apiToken = configuration["XiaotieLicenseAPIToken"] as? String, !apiToken.isEmpty,
              let endpoint = configuration["XiaotieLicenseEndpoint"] as? String,
              let url = URL(string: endpoint), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { throw Problem.configuration }
        let normalized = try code.map(Self.normalizedCode)
        let container = CKContainer(identifier: containerID)
        guard try await container.accountStatus() == .available else { throw Problem.account }
        let account = try await container.userRecordID()
        let token = try await webToken(for: container, apiToken: apiToken)
        var request = URLRequest(url: url.appendingPathComponent("v1").appendingPathComponent(normalized == nil ? "restore" : "redeem"))
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Request(icloudToken: token, code: normalized))
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw Problem.rejected("service_unavailable")
        }
        guard http.statusCode == 200, let active = reply.active else { throw Problem.rejected(reply.error ?? "service_unavailable") }
        try Task.checkCancellation()
        guard try await container.userRecordID() == account else { throw Problem.account }
        return active
    }

    func setVerified(_ active: Bool) {
        // Periodic checks and the account-change notification revoke this session sooner.
        verifiedUntil = active ? uptime() + 86_400 : 0
    }

    static func normalizedCode(_ text: String) throws -> String {
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.utf8.count == 38, code.range(of: #"\AXT(?:-[A-F0-9]{8}){4}\z"#, options: .regularExpression) != nil else {
            throw Problem.rejected("invalid_code")
        }
        return code
    }

    private func webToken(for container: CKContainer, apiToken: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let operation = CKFetchWebAuthTokenOperation(apiToken: apiToken)
            operation.qualityOfService = .userInitiated
            operation.fetchWebAuthTokenResultBlock = { result in continuation.resume(with: result) }
            container.privateCloudDatabase.add(operation)
        }
    }
}
#endif
