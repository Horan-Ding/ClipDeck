import Foundation
import Darwin

private enum KeyboardRelayWaitOutcome: Sendable {
    case received(KeyboardRelayReply)
    case timeout
    case cancelled
}

private final class KeyboardRelayWaiter: @unchecked Sendable {
    private let lock = NSLock()
    private var result: KeyboardRelayWaitOutcome?
    private var continuation: CheckedContinuation<KeyboardRelayWaitOutcome, Never>?

    func finish(_ value: KeyboardRelayWaitOutcome) {
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        result = value
        let callback = continuation
        continuation = nil
        lock.unlock()
        callback?.resume(returning: value)
    }

    func value() async -> KeyboardRelayWaitOutcome {
        await withCheckedContinuation { callback in
            lock.lock()
            if let result { lock.unlock(); callback.resume(returning: result) }
            else { continuation = callback; lock.unlock() }
        }
    }
}

/// The only shared-file writer for this experiment. It never opens an app,
/// reads the clipboard, receives cursor metadata, or retries a text insertion.
actor KeyboardRelayClient {
    static let shared = KeyboardRelayClient()
    private var inFlight = false
    private let directoryOverride: URL?

    init(directory: URL? = nil) { directoryOverride = directory }

    /// A killed intent cannot run its defer. Clean only this protocol's stale
    /// request on the next host activation, while respecting other senders.
    func cleanupAbandonedRequest(now: Date = Date()) throws {
        guard !inFlight else { return }
        let directory = try directoryOverride ?? KeyboardRelayConfiguration.sharedDirectory()
        let file = directory.appendingPathComponent(KeyboardRelayConfiguration.requestFileName)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let lockURL = directory.appendingPathComponent(KeyboardRelayConfiguration.lockFileName)
        let descriptor = lockURL.path.withCString { Darwin.open($0, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR) }
        guard descriptor >= 0 else { throw KeyboardRelayError.sharedContainerUnavailable }
        defer { Darwin.close(descriptor) }
        guard Darwin.lockf(descriptor, F_TLOCK, 0) == 0 else { return }
        defer { _ = Darwin.lockf(descriptor, F_ULOCK, 0) }
        if let request = try? KeyboardRelayConfiguration.readRequest(directory: directory),
           request.isValid(at: now) { return }
        try FileManager.default.removeItem(at: file)
    }

    func prepare() async throws -> UUID {
        let request = KeyboardRelayRequest.prepare()
        let reply = try await send(request)
        guard reply == .prepared else { throw KeyboardRelayError.rejected(reply) }
        return request.id
    }

    func commit(sessionToken: UUID, text: String) async throws {
        let request = KeyboardRelayRequest.commit(sessionToken: sessionToken, text: text)
        guard request.isValid(at: request.createdAt) else { throw KeyboardRelayError.invalidRequest }
        let reply = try await send(request)
        guard reply == .confirmed else { throw KeyboardRelayError.rejected(reply) }
    }

    private func send(_ request: KeyboardRelayRequest) async throws -> KeyboardRelayReply {
        guard !inFlight else { throw KeyboardRelayError.busy }
        inFlight = true
        defer { inFlight = false }
        try Task.checkCancellation()
        let directory = try directoryOverride ?? KeyboardRelayConfiguration.sharedDirectory()
        // No directory is created by the keyboard. This host-only writer may
        // prepare its explicit app-group location (or a temporary QA directory).
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lockURL = directory.appendingPathComponent(KeyboardRelayConfiguration.lockFileName)
        let descriptor = lockURL.path.withCString { Darwin.open($0, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR) }
        guard descriptor >= 0 else { throw KeyboardRelayError.sharedContainerUnavailable }
        defer { Darwin.close(descriptor) }
        guard Darwin.lockf(descriptor, F_TLOCK, 0) == 0 else { throw KeyboardRelayError.busy }
        defer { _ = Darwin.lockf(descriptor, F_ULOCK, 0) }

        let file = directory.appendingPathComponent(KeyboardRelayConfiguration.requestFileName)
        let waiter = KeyboardRelayWaiter()
        let observations = KeyboardRelayReply.allCases.map { reply in
            KeyboardRelaySignal.observeReply(requestID: request.id, reply: reply) {
                waiter.finish(.received(reply))
            }
        }
        defer { for observation in observations { observation.cancel() } }
        let timeout = Task.detached {
            do {
                try await Task.sleep(nanoseconds: UInt64(KeyboardRelayConfiguration.acknowledgementTimeout * 1_000_000_000))
                waiter.finish(.timeout)
            } catch { /* Normal completion cancels the timeout. */ }
        }
        defer { timeout.cancel() }
        defer { try? FileManager.default.removeItem(at: file) }
        let bytes = try JSONEncoder().encode(request)
        guard bytes.count <= KeyboardRelayConfiguration.maximumFileBytes else { throw KeyboardRelayError.invalidRequest }
        #if os(iOS)
        try bytes.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try bytes.write(to: file, options: [.atomic])
        #endif
        var protectedFile = file
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try? protectedFile.setResourceValues(attributes)
        try Task.checkCancellation()
        KeyboardRelaySignal.postRequest()
        let result = await withTaskCancellationHandler(operation: {
            await waiter.value()
        }, onCancel: {
            waiter.finish(.cancelled)
        })
        switch result {
        case .received(let reply): return reply
        case .timeout: throw KeyboardRelayError.timeout(request.phase)
        case .cancelled: throw CancellationError()
        }
    }
}
