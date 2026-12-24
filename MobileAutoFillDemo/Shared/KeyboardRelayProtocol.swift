import Foundation

/// Experimental, local-only request format. Only the containing app writes it;
/// the standard-access keyboard reads it and keeps target state in its memory.
enum KeyboardRelayConfiguration {
    static let appGroup = "group.dev.xiaotie.autofilldemo"
    static let requestFileName = "keyboard-relay-request-v1.json"
    static let lockFileName = "keyboard-relay-request-v1.lock"
    static let maximumFileBytes = 512 * 1_024
    static let maximumTextCharacters = 65_536
    static let requestLifetime: TimeInterval = 0.95
    static let acknowledgementTimeout: TimeInterval = 1.6
    static let sessionLifetime: TimeInterval = 45

    static func sharedDirectory() throws -> URL {
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
            throw KeyboardRelayError.sharedContainerUnavailable
        }
        return url
    }

    /// Read access only: this never creates a directory or mutates a file.
    static func readRequest(directory: URL? = nil) throws -> KeyboardRelayRequest? {
        let root = try directory ?? sharedDirectory()
        let url = root.appendingPathComponent(requestFileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              (values.fileSize ?? 0) <= maximumFileBytes else { throw KeyboardRelayError.invalidRequest }
        return try JSONDecoder().decode(KeyboardRelayRequest.self, from: Data(contentsOf: url))
    }
}

enum KeyboardRelayPhase: String, Codable, Sendable { case prepare, commit }

enum KeyboardRelayReply: String, Codable, CaseIterable, Sendable {
    case prepared
    case confirmed
    case unconfirmed
    case inactive
    case pendingPinyin
    case selectionPresent
    case contextUnavailable
    case contextChanged
    case expired
    case sessionMissing
    case invalidRequest
}

enum KeyboardRelayError: LocalizedError {
    case sharedContainerUnavailable
    case busy
    case invalidRequest
    case timeout(KeyboardRelayPhase)
    case rejected(KeyboardRelayReply)

    var errorDescription: String? {
        switch self {
        case .sharedContainerUnavailable:
            "小贴的共享通道尚不可用。请先打开小贴 App，再回目标输入框切换到小贴键盘。"
        case .busy:
            "已有一次快捷填入正在处理，请稍后再试。"
        case .invalidRequest:
            "这次快捷填入参数无效，请重新呼出。"
        case .timeout(.prepare):
            "小贴键盘没有回应。请先在目标输入框切换到小贴键盘，再运行快捷指令。"
        case .timeout(.commit):
            "无法确认键盘是否已经处理这次填入。请先查看输入框，避免重复操作。"
        case .rejected(let reply):
            switch reply {
            case .inactive:
                "请先在目标输入框切换到小贴键盘，再运行快捷指令。"
            case .pendingPinyin:
                "请先确认正在输入的拼音，再运行快捷填入。"
            case .selectionPresent:
                "请先把光标放到要填入的位置，取消当前文字选区后重试。"
            case .contextUnavailable:
                "此输入框暂不能核对输入位置，请从小贴键盘的“记录”里点选。"
            case .contextChanged, .sessionMissing, .expired:
                "输入位置或快捷会话已变化，请重新呼出。"
            case .unconfirmed:
                "键盘已发出输入请求，但无法核实结果。请先查看输入框，避免重复操作。"
            case .invalidRequest, .prepared, .confirmed:
                "这次快捷填入参数无效，请重新呼出。"
            }
        }
    }
}

struct KeyboardRelayRequest: Codable, Sendable {
    var schema = 1
    let id: UUID
    let phase: KeyboardRelayPhase
    let sessionToken: UUID?
    let text: String?
    let createdAt: Date
    let expiresAt: Date

    static func prepare(id: UUID = UUID(), now: Date = Date()) -> Self {
        Self(id: id, phase: .prepare, sessionToken: nil, text: nil, createdAt: now,
             expiresAt: now.addingTimeInterval(KeyboardRelayConfiguration.requestLifetime))
    }

    static func commit(sessionToken: UUID, text: String, id: UUID = UUID(), now: Date = Date()) -> Self {
        Self(id: id, phase: .commit, sessionToken: sessionToken, text: text, createdAt: now,
             expiresAt: now.addingTimeInterval(KeyboardRelayConfiguration.requestLifetime))
    }

    func isValid(at now: Date) -> Bool {
        let lifetime = expiresAt.timeIntervalSince(createdAt)
        guard schema == 1, lifetime > 0, lifetime <= 2,
              createdAt.timeIntervalSince(now) <= 0.25, now <= expiresAt else { return false }
        switch phase {
        case .prepare: return sessionToken == nil && text == nil
        case .commit:
            guard sessionToken != nil, let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.count <= KeyboardRelayConfiguration.maximumTextCharacters else { return false }
            return true
        }
    }
}

/// The adapter supplies bounded context transiently. Only its fingerprint is
/// retained in a prepared session; it is never sent to the containing app.
struct KeyboardRelayCursorContext: Sendable {
    let documentIdentifier: UUID
    let before: String?
    let after: String?
    let hasText: Bool
    let hasSelection: Bool

    init(documentIdentifier: UUID, before: String?, after: String?, hasText: Bool, hasSelection: Bool) {
        self.documentIdentifier = documentIdentifier
        self.before = before.map { String($0.suffix(65)) }
        self.after = after.map { String($0.prefix(32)) }
        self.hasText = hasText
        self.hasSelection = hasSelection
    }

    var canVerifyPosition: Bool {
        !hasSelection && (!hasText || !(before ?? "").isEmpty || !(after ?? "").isEmpty)
    }

    var fingerprint: KeyboardRelayCursorFingerprint {
        KeyboardRelayCursorFingerprint(documentIdentifier: documentIdentifier,
                                       beforeHash: (before ?? "").hashValue,
                                       afterHash: (after ?? "").hashValue, hasText: hasText)
    }
}

struct KeyboardRelayCursorFingerprint: Equatable, Sendable {
    let documentIdentifier: UUID
    let beforeHash: Int
    let afterHash: Int
    let hasText: Bool
}

/// Exact delivery is not observable in every host. This deliberately requires
/// both an expected bounded suffix and a visible change from the pre-edit state.
enum KeyboardRelayInsertionVerification {
    static func isConsistent(text: String, before: KeyboardRelayCursorContext,
                             after: KeyboardRelayCursorContext) -> Bool {
        guard before.documentIdentifier == after.documentIdentifier,
              !after.hasSelection, after.hasText,
              (before.after ?? "").hashValue == (after.after ?? "").hashValue,
              let observed = after.before else { return false }
        let expected = String(((before.before ?? "") + text).suffix(65))
        return observed == expected && before.fingerprint != after.fingerprint
    }
}

/// Pure state machine used by the real receiver and fixed-fixture validation.
/// A consumed insertion cannot be repeated, even before its ACK is finalized.
struct KeyboardRelaySessionState {
    enum Decision {
        case reply(KeyboardRelayReply)
        case insert(text: String, before: KeyboardRelayCursorContext)
        case ignorePendingDuplicate
    }
    private struct Session {
        let token: UUID
        let target: KeyboardRelayCursorFingerprint
        let deadline: TimeInterval
    }
    private enum Handling {
        case pending(TimeInterval)
        case completed(KeyboardRelayReply, TimeInterval)
        var expiry: TimeInterval {
            switch self { case .pending(let value), .completed(_, let value): value }
        }
    }
    private var session: Session?
    private var handled: [UUID: Handling] = [:]

    mutating func invalidateSession() { session = nil }

    mutating func process(_ request: KeyboardRelayRequest, active: Bool,
                          context: KeyboardRelayCursorContext?, hasPendingPinyin: Bool,
                          now: Date, uptime: TimeInterval) -> Decision {
        handled = handled.filter { $0.value.expiry > uptime }
        if let previous = handled[request.id] {
            switch previous {
            case .pending: return .ignorePendingDuplicate
            case .completed(let status, _): return .reply(status)
            }
        }
        func failure(_ status: KeyboardRelayReply) -> Decision { .reply(status) }
        guard request.isValid(at: now) else {
            if request.sessionToken == session?.token { session = nil }
            let status: KeyboardRelayReply = now > request.expiresAt ? .expired : .invalidRequest
            complete(request.id, reply: status, uptime: uptime)
            return failure(status)
        }
        if request.phase == .prepare { session = nil }
        guard active else { return reject(request, .inactive, uptime: uptime) }
        guard !hasPendingPinyin else { return reject(request, .pendingPinyin, uptime: uptime) }
        guard let context else { return reject(request, .contextUnavailable, uptime: uptime) }
        guard !context.hasSelection else { return reject(request, .selectionPresent, uptime: uptime) }
        guard context.canVerifyPosition else { return reject(request, .contextUnavailable, uptime: uptime) }
        switch request.phase {
        case .prepare:
            session = Session(token: request.id, target: context.fingerprint,
                              deadline: uptime + KeyboardRelayConfiguration.sessionLifetime)
            complete(request.id, reply: .prepared, uptime: uptime)
            return .reply(.prepared)
        case .commit:
            guard let prepared = session, request.sessionToken == prepared.token else {
                return reject(request, .sessionMissing, uptime: uptime)
            }
            guard uptime <= prepared.deadline else { return reject(request, .expired, uptime: uptime) }
            guard context.fingerprint == prepared.target else { return reject(request, .contextChanged, uptime: uptime) }
            guard let text = request.text else { return reject(request, .invalidRequest, uptime: uptime) }
            session = nil
            handled[request.id] = .pending(uptime + 60)
            trimHandled()
            return .insert(text: text, before: context)
        }
    }

    mutating func complete(_ requestID: UUID, reply: KeyboardRelayReply, uptime: TimeInterval) {
        handled[requestID] = .completed(reply, uptime + 60)
        trimHandled()
    }

    private mutating func reject(_ request: KeyboardRelayRequest, _ reply: KeyboardRelayReply,
                                 uptime: TimeInterval) -> Decision {
        if request.phase == .commit, request.sessionToken == session?.token { session = nil }
        complete(request.id, reply: reply, uptime: uptime)
        return .reply(reply)
    }

    private mutating func trimHandled() {
        if handled.count > 32 {
            let excess = handled.sorted { $0.value.expiry < $1.value.expiry }.prefix(handled.count - 32)
            for entry in excess { handled.removeValue(forKey: entry.key) }
        }
    }
}
