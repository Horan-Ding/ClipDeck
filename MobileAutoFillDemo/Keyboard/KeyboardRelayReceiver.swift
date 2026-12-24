import Foundation

/// Adapter for the currently visible keyboard. It does not write shared files,
/// replay at viewDidAppear, launch another app, or adopt host text as history.
@MainActor
final class KeyboardRelayReceiver {
    typealias Active = @MainActor () -> Bool
    typealias Context = @MainActor () -> KeyboardRelayCursorContext?
    typealias PendingPinyin = @MainActor () -> Bool
    typealias Insert = @MainActor (String) -> Void

    private let isActive: Active
    private let context: Context
    private let hasPendingPinyin: PendingPinyin
    private let insert: Insert
    private let reader: () throws -> KeyboardRelayRequest?
    private var state = KeyboardRelaySessionState()
    private var observation: KeyboardRelaySignalObservation?
    private var verification: Task<Void, Never>?
    private var listening = false

    init(isActive: @escaping Active, context: @escaping Context,
         hasPendingPinyin: @escaping PendingPinyin, insert: @escaping Insert,
         requestReader: (() throws -> KeyboardRelayRequest?)? = nil) {
        self.isActive = isActive
        self.context = context
        self.hasPendingPinyin = hasPendingPinyin
        self.insert = insert
        reader = requestReader ?? { try KeyboardRelayConfiguration.readRequest() }
    }

    func start() {
        guard !listening else { return }
        listening = true
        observation = KeyboardRelaySignal.observeRequest { [weak self] in
            Task { @MainActor [weak self] in self?.receiveNotification() }
        }
        // Intentionally do not read a preexisting file here. A keyboard that
        // launches later must not replay a command meant for a previous field.
    }

    func stop() {
        listening = false
        observation?.cancel()
        observation = nil
        verification?.cancel()
        verification = nil
        state = KeyboardRelaySessionState()
    }

    /// Call for a definite target-field change; temporary hiding alone need
    /// not invalidate a token, but final delivery always requires an active view.
    func invalidatePreparedSession() { state.invalidateSession() }

    private func receiveNotification() {
        guard listening else { return }
        let request: KeyboardRelayRequest
        do { guard let value = try reader() else { return }; request = value }
        catch { return } // No decodable nonce exists; the sender must time out.
        let active = isActive()
        let target = active ? context() : nil
        let pending = active ? hasPendingPinyin() : false
        switch state.process(request, active: active, context: target, hasPendingPinyin: pending,
                             now: Date(), uptime: ProcessInfo.processInfo.systemUptime) {
        case .reply(let reply):
            KeyboardRelaySignal.postReply(requestID: request.id, reply: reply)
        case .ignorePendingDuplicate:
            break
        case .insert(let text, let before):
            // The state machine consumed the session before this synchronous
            // call. There is no delayed insertion and no automatic retry.
            insert(text)
            verification?.cancel()
            verification = Task { @MainActor [weak self] in
                await self?.verifyInsertion(requestID: request.id, text: text, before: before)
            }
        }
    }

    private func verifyInsertion(requestID: UUID, text: String, before: KeyboardRelayCursorContext) async {
        var reply = KeyboardRelayReply.unconfirmed
        for delay: UInt64 in [0, 40_000_000, 120_000_000, 180_000_000] {
            if delay > 0 {
                do { try await Task.sleep(nanoseconds: delay) }
                catch { return }
            }
            guard !Task.isCancelled, listening else { return }
            guard isActive(), let after = context(), after.documentIdentifier == before.documentIdentifier else { break }
            if KeyboardRelayInsertionVerification.isConsistent(text: text, before: before, after: after) {
                reply = .confirmed
                break
            }
        }
        state.complete(requestID, reply: reply, uptime: ProcessInfo.processInfo.systemUptime)
        KeyboardRelaySignal.postReply(requestID: requestID, reply: reply)
    }

    deinit {
        observation?.cancel()
        verification?.cancel()
    }
}
