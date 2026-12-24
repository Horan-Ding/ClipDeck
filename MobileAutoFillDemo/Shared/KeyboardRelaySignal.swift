import Foundation
import CoreFoundation

private final class KeyboardRelaySignalRegistry: @unchecked Sendable {
    static let shared = KeyboardRelaySignalRegistry()
    private let lock = NSLock()
    private var nextIdentifier: UInt = 1
    private var handlers: [UInt: @Sendable () -> Void] = [:]

    func add(_ handler: @escaping @Sendable () -> Void) -> UInt {
        lock.lock(); defer { lock.unlock() }
        precondition(nextIdentifier < UInt.max)
        let identifier = nextIdentifier
        nextIdentifier += 1
        handlers[identifier] = handler
        return identifier
    }

    func remove(_ identifier: UInt) {
        lock.lock(); defer { lock.unlock() }
        handlers.removeValue(forKey: identifier)
    }

    func deliver(_ identifier: UInt) {
        lock.lock(); let handler = handlers[identifier]; lock.unlock()
        if let handler { DispatchQueue.main.async(execute: handler) }
    }
}

private let keyboardRelayDarwinCallback: CFNotificationCallback = { _, observer, _, _, _ in
    guard let observer else { return }
    // The observer is an opaque, never-reused integer handle. It is never
    // dereferenced, so a queued callback cannot access a released Swift object.
    KeyboardRelaySignalRegistry.shared.deliver(UInt(bitPattern: observer))
}

final class KeyboardRelaySignalObservation: @unchecked Sendable {
    private let identifier: UInt
    private let name: CFString
    private let lock = NSLock()
    private var cancelled = false

    fileprivate init(name: String, handler: @escaping @Sendable () -> Void) {
        self.name = name as CFString
        identifier = KeyboardRelaySignalRegistry.shared.add(handler)
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        UnsafeRawPointer(bitPattern: identifier), keyboardRelayDarwinCallback,
                                        self.name, nil, .deliverImmediately)
    }

    func cancel() {
        lock.lock()
        guard !cancelled else { lock.unlock(); return }
        cancelled = true
        lock.unlock()
        KeyboardRelaySignalRegistry.shared.remove(identifier)
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                           UnsafeRawPointer(bitPattern: identifier),
                                           CFNotificationName(rawValue: name), nil)
    }

    deinit { cancel() }
}

/// Signals contain only random request IDs and result codes, never text or
/// cursor metadata. A successful post is not evidence of receiver delivery.
enum KeyboardRelaySignal {
    private static let prefix = "dev.xiaotie.autofilldemo.keyboardRelay.v1"
    private static var requestName: String { prefix + ".request" }

    static func observeRequest(_ handler: @escaping @Sendable () -> Void) -> KeyboardRelaySignalObservation {
        KeyboardRelaySignalObservation(name: requestName, handler: handler)
    }

    static func observeReply(requestID: UUID, reply: KeyboardRelayReply,
                             _ handler: @escaping @Sendable () -> Void) -> KeyboardRelaySignalObservation {
        KeyboardRelaySignalObservation(name: replyName(requestID: requestID, reply: reply), handler: handler)
    }

    static func postRequest() { post(requestName) }
    static func postReply(requestID: UUID, reply: KeyboardRelayReply) {
        post(replyName(requestID: requestID, reply: reply))
    }

    private static func replyName(requestID: UUID, reply: KeyboardRelayReply) -> String {
        prefix + ".ack." + requestID.uuidString.lowercased() + "." + reply.rawValue
    }

    private static func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(rawValue: name as CFString), nil, nil, true)
    }
}
