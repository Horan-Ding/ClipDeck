import Foundation

private struct SmokeFailure: Error { let name: String }

@main
struct KeyboardRelaySmoke {
    static func main() async throws {
        var checks: [String] = []
        func check(_ name: String, _ condition: @autoclosure () throws -> Bool) throws {
            guard try condition() else { throw SmokeFailure(name: name) }
            checks.append(name)
        }
        func reply(_ decision: KeyboardRelaySessionState.Decision) -> KeyboardRelayReply? {
            if case .reply(let value) = decision { return value }; return nil
        }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let doc = UUID()
        let empty = KeyboardRelayCursorContext(documentIdentifier: doc, before: nil, after: nil,
                                               hasText: false, hasSelection: false)
        let populated = KeyboardRelayCursorContext(documentIdentifier: doc, before: "left", after: "right",
                                                   hasText: true, hasSelection: false)
        func prepared(_ context: KeyboardRelayCursorContext? = nil) -> (KeyboardRelaySessionState, KeyboardRelayRequest) {
            var state = KeyboardRelaySessionState()
            let request = KeyboardRelayRequest.prepare(now: date)
            _ = state.process(request, active: true, context: context ?? empty, hasPendingPinyin: false, now: date, uptime: 100)
            return (state, request)
        }
        func commit(_ token: UUID, _ text: String = "XT-BRIDGE-01") -> KeyboardRelayRequest {
            KeyboardRelayRequest.commit(sessionToken: token, text: text, now: date.addingTimeInterval(1))
        }
        var state = KeyboardRelaySessionState()
        let prepare = KeyboardRelayRequest.prepare(now: date)
        try check("empty-nil-context-can-prepare", reply(state.process(prepare, active: true, context: empty,
                    hasPendingPinyin: false, now: date, uptime: 100)) == .prepared)
        let insertion = commit(prepare.id)
        let first = state.process(insertion, active: true, context: empty, hasPendingPinyin: false,
                                  now: date.addingTimeInterval(1), uptime: 101)
        if case .insert(let text, _) = first { try check("fixed-text-delivered-to-adapter", text == "XT-BRIDGE-01") }
        else { throw SmokeFailure(name: "fixed-text-delivered-to-adapter") }
        if case .ignorePendingDuplicate = state.process(insertion, active: true, context: empty, hasPendingPinyin: false,
                                                        now: date.addingTimeInterval(1.1), uptime: 101.1) {
            try check("duplicate-before-final-ack-does-not-insert", true)
        } else { throw SmokeFailure(name: "duplicate-before-final-ack-does-not-insert") }
        state.complete(insertion.id, reply: .confirmed, uptime: 101.2)
        try check("duplicate-after-final-ack-returns-same-status", reply(state.process(insertion, active: true,
                    context: empty, hasPendingPinyin: false, now: date.addingTimeInterval(1.2), uptime: 101.2)) == .confirmed)
        try check("consumed-session-cannot-insert-again", reply(state.process(commit(prepare.id), active: true,
                    context: empty, hasPendingPinyin: false, now: date.addingTimeInterval(1), uptime: 101.3)) == .sessionMissing)

        let noCommit = prepared()
        try check("prepare-alone-cancel-path-has-no-insertion", noCommit.1.phase == .prepare && noCommit.1.text == nil)
        var freshProcess = KeyboardRelaySessionState()
        try check("process-restart-does-not-restore-session", reply(freshProcess.process(commit(noCommit.1.id), active: true,
                    context: empty, hasPendingPinyin: false, now: date.addingTimeInterval(1), uptime: 101)) == .sessionMissing)
        for (name, active, pending, context, expected) in [
            ("inactive-prepare-rejected", false, false, empty, KeyboardRelayReply.inactive),
            ("pending-pinyin-prepare-rejected", true, true, empty, .pendingPinyin),
            ("selection-prepare-rejected", true, false, KeyboardRelayCursorContext(documentIdentifier: doc, before: "a", after: "b", hasText: true, hasSelection: true), .selectionPresent),
            ("nonempty-hidden-context-rejected", true, false, KeyboardRelayCursorContext(documentIdentifier: doc, before: nil, after: nil, hasText: true, hasSelection: false), .contextUnavailable)
        ] {
            var s = KeyboardRelaySessionState()
            try check(name, reply(s.process(KeyboardRelayRequest.prepare(now: date), active: active, context: context,
                         hasPendingPinyin: pending, now: date, uptime: 100)) == expected)
        }
        let normalEnd = KeyboardRelayCursorContext(documentIdentifier: doc, before: "known", after: nil,
                                                   hasText: true, hasSelection: false)
        var endState = KeyboardRelaySessionState()
        try check("normal-document-end-with-nil-after-allowed", reply(endState.process(KeyboardRelayRequest.prepare(now: date),
                    active: true, context: normalEnd, hasPendingPinyin: false, now: date, uptime: 100)) == .prepared)
        for (name, context) in [
            ("changed-document-rejected", KeyboardRelayCursorContext(documentIdentifier: UUID(), before: "left", after: "right", hasText: true, hasSelection: false)),
            ("changed-before-cursor-rejected", KeyboardRelayCursorContext(documentIdentifier: doc, before: "changed", after: "right", hasText: true, hasSelection: false)),
            ("changed-after-cursor-rejected", KeyboardRelayCursorContext(documentIdentifier: doc, before: "left", after: "changed", hasText: true, hasSelection: false))
        ] {
            var (s, p) = prepared(populated)
            try check(name, reply(s.process(commit(p.id), active: true, context: context, hasPendingPinyin: false,
                         now: date.addingTimeInterval(1), uptime: 101)) == .contextChanged)
            try check(name + "-invalidates-old-token", reply(s.process(commit(p.id), active: true, context: populated,
                         hasPendingPinyin: false, now: date.addingTimeInterval(1), uptime: 101.1)) == .sessionMissing)
        }
        var (expiredState, expiredToken) = prepared()
        try check("session-uses-monotonic-forty-five-second-limit", reply(expiredState.process(commit(expiredToken.id), active: true,
                    context: empty, hasPendingPinyin: false, now: date.addingTimeInterval(1), uptime: 146)) == .expired)
        var (pendingState, pendingToken) = prepared()
        try check("pinyin-started-after-prepare-rejected", reply(pendingState.process(commit(pendingToken.id), active: true,
                    context: empty, hasPendingPinyin: true, now: date.addingTimeInterval(1), uptime: 101)) == .pendingPinyin)
        var (inactiveState, inactiveToken) = prepared()
        try check("hidden-keyboard-never-inserts", reply(inactiveState.process(commit(inactiveToken.id), active: false,
                    context: nil, hasPendingPinyin: false, now: date.addingTimeInterval(1), uptime: 101)) == .inactive)
        var invalidState = KeyboardRelaySessionState()
        try check("expired-command-rejected", reply(invalidState.process(prepare, active: true, context: empty,
                    hasPendingPinyin: false, now: date.addingTimeInterval(2), uptime: 100)) == .expired)
        var schema = KeyboardRelayRequest.prepare(now: date); schema.schema = 2
        try check("unknown-schema-rejected", reply(invalidState.process(schema, active: true, context: empty,
                    hasPendingPinyin: false, now: date, uptime: 100)) == .invalidRequest)
        try check("newline-only-cannot-trigger-return", !KeyboardRelayRequest.commit(sessionToken: UUID(), text: "\n", now: date).isValid(at: date))
        try check("oversized-text-rejected", !KeyboardRelayRequest.commit(sessionToken: UUID(), text: String(repeating: "x", count: 65_537), now: date).isValid(at: date))
        let excessiveTTL = KeyboardRelayRequest(id: UUID(), phase: .prepare, sessionToken: nil, text: nil,
                                              createdAt: date, expiresAt: date.addingTimeInterval(10))
        try check("oversized-command-window-rejected", !excessiveTTL.isValid(at: date))
        let future = KeyboardRelayRequest.prepare(now: date.addingTimeInterval(1))
        try check("future-command-rejected", !future.isValid(at: date))
        let after = KeyboardRelayCursorContext(documentIdentifier: doc, before: "XT-BRIDGE-01", after: nil,
                                               hasText: true, hasSelection: false)
        try check("known-empty-to-text-change-verifies", KeyboardRelayInsertionVerification.isConsistent(text: "XT-BRIDGE-01", before: empty, after: after))
        try check("unchanged-context-does-not-fake-confirmation", !KeyboardRelayInsertionVerification.isConsistent(text: "XT-BRIDGE-01", before: populated, after: populated))
        let repeated = KeyboardRelayCursorContext(documentIdentifier: doc, before: String(repeating: "x", count: 65), after: nil, hasText: true, hasSelection: false)
        try check("same-bounded-suffix-is-unconfirmed", !KeyboardRelayInsertionVerification.isConsistent(text: String(repeating: "x", count: 65), before: repeated, after: repeated))

        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("xiaotie-relay-smoke-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try check("readonly-missing-request-is-empty", try KeyboardRelayConfiguration.readRequest(directory: temporary) == nil)
        let file = temporary.appendingPathComponent(KeyboardRelayConfiguration.requestFileName)
        try JSONEncoder().encode(prepare).write(to: file, options: .atomic)
        try check("readonly-request-roundtrip", try KeyboardRelayConfiguration.readRequest(directory: temporary)?.id == prepare.id)
        try Data(repeating: 0, count: KeyboardRelayConfiguration.maximumFileBytes + 1).write(to: file)
        do { _ = try KeyboardRelayConfiguration.readRequest(directory: temporary); throw SmokeFailure(name: "oversized-file-rejected") }
        catch is KeyboardRelayError { try check("oversized-file-rejected", true) }

        let client = KeyboardRelayClient(directory: temporary)
        try JSONEncoder().encode(prepare).write(to: file, options: .atomic)
        try await client.cleanupAbandonedRequest(now: date)
        try check("host-cleanup-preserves-live-request", FileManager.default.fileExists(atPath: file.path))
        try await client.cleanupAbandonedRequest(now: date.addingTimeInterval(2))
        try check("host-cleanup-removes-expired-request", !FileManager.default.fileExists(atPath: file.path))
        try Data("interrupted-request".utf8).write(to: file)
        try await client.cleanupAbandonedRequest(now: date)
        try check("host-cleanup-removes-corrupt-request", !FileManager.default.fileExists(atPath: file.path))
        do { _ = try await client.prepare(); throw SmokeFailure(name: "no-ack-must-time-out") }
        catch KeyboardRelayError.timeout(.prepare) { try check("no-ack-must-time-out", true) }
        try check("timeout-removes-transient-text-request", !FileManager.default.fileExists(atPath: file.path))
        let cancellation = Task { try await client.prepare() }
        try await Task.sleep(nanoseconds: 50_000_000)
        cancellation.cancel()
        do { _ = try await cancellation.value; throw SmokeFailure(name: "cancellation-propagates") }
        catch is CancellationError { try check("cancellation-propagates", true) }
        try check("cancellation-cleans-transient-request", !FileManager.default.fileExists(atPath: file.path))
        let output: [String: Any] = ["passed": true, "checksPassed": checks.count, "checks": checks,
            "compiledOn": "libin", "fixedFixturesOnly": true, "phoneAccessed": false,
            "keyboardSandboxValidated": false, "realHostInsertionValidated": false,
            "notificationRuntimeScope": "No receiver ACK; remote non-keyboard process only verifies timeout/cancellation cleanup"]
        print(String(data: try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys]), encoding: .utf8)!)
    }
}
