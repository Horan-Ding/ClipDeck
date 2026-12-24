import Foundation
import CoreFoundation
import Darwin

// Unsandboxed remote macOS transport probe only. This cannot establish that a
// standard-access iPhone keyboard is allowed to exchange Darwin notifications.
#if RELAY_RECEIVER_PROBE
@main
struct KeyboardRelayIPCProbe {
    @MainActor
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let document = UUID()
        var value = ""
        var insertions = 0
        var insertedAt: Date?
        let receiver = KeyboardRelayReceiver(isActive: { true }, context: {
            KeyboardRelayCursorContext(documentIdentifier: document, before: value, after: "",
                                       hasText: !value.isEmpty, hasSelection: false)
        }, hasPendingPinyin: { false }, insert: { text in
            value += text
            insertions += 1
            insertedAt = Date()
        }, requestReader: { try KeyboardRelayConfiguration.readRequest(directory: directory) })
        receiver.start()
        print("relay-receiver-ready")
        fflush(stdout)
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.03, true)
            if let insertedAt, Date().timeIntervalSince(insertedAt) > 0.5 { break }
        }
        receiver.stop()
        let passed = value == "XT-BRIDGE-01" && insertions == 1
        print("receiver-fixed-fixture-checked: \(passed), insertion-count: \(insertions)")
        if !passed { exit(1) }
    }
}
#else
@main
struct KeyboardRelayIPCProbe {
    static func main() async throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let client = KeyboardRelayClient(directory: directory)
        let token = try await client.prepare()
        try await client.commit(sessionToken: token, text: "XT-BRIDGE-01")
        print("client-two-phase-confirmed: true")
    }
}
#endif
