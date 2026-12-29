import AppKit
import Carbon
import Darwin
import Security
import os

@MainActor final class PasteHelper: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: DirectPasteIPC.helperID, category: "Permissions")
    private let receiverQueue = DispatchQueue(label: "dev.clipdeck.direct.helper.receiver")
    private var listener: DispatchSourceRead?
    private var hostURL: URL {
        // Helper.app sits under the parent app's Contents/Library/LoginItems.
        Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath()
    }
    private var hostRequirement: SecRequirement?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard Bundle.main.bundleIdentifier == DirectPasteIPC.helperID,
              Bundle(url: hostURL)?.bundleIdentifier == DirectPasteIPC.appID,
              DirectPasteIPC.helperURL(in: hostURL).path == Bundle.main.bundleURL.resolvingSymlinksInPath().path,
              runListener() else { NSApp.terminate(nil); return }
        requestPermission()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        requestPermission()
        return false
    }

    private func requestPermission() {
        guard !CGPreflightPostEventAccess() else { return }
        log.info("Requesting permission to post paste keyboard events")
        _ = CGRequestPostEventAccess()
    }

    private func runListener() -> Bool {
        var ownCode: SecCode?
        var ownStaticCode: SecStaticCode?
        var signingInfo: CFDictionary?
        guard SecCodeCopySelf([], &ownCode) == errSecSuccess, let ownCode,
              SecCodeCopyStaticCode(ownCode, [], &ownStaticCode) == errSecSuccess, let ownStaticCode,
              SecCodeCopySigningInformation(ownStaticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &signingInfo) == errSecSuccess else { return false }
        if let team = (signingInfo as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String {
            guard team.count == 10, team.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
            let match = "identifier \"\(DirectPasteIPC.appID)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
            guard SecRequirementCreateWithString(match as CFString, [], &hostRequirement) == errSecSuccess else { return false }
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              DirectPasteIPC.withAddress({ address, length in
                  // A second Helper cannot replace a live socket; remove only a stale socket from our user.
                  if Darwin.bind(fd, address, length) == 0 { return true }
                  guard errno == EADDRINUSE else { return false }
                  let probe = socket(AF_UNIX, SOCK_STREAM, 0)
                  guard probe >= 0 else { return false }
                  defer { close(probe) }
                  guard fcntl(probe, F_SETFL, O_NONBLOCK) == 0,
                        connect(probe, address, length) != 0, errno == ECONNREFUSED else { return false }
                  return address.withMemoryRebound(to: sockaddr_un.self, capacity: 1) { swiftAddress in
                      withUnsafeBytes(of: swiftAddress.pointee.sun_path) { bytes in
                          let path = bytes.baseAddress!.assumingMemoryBound(to: CChar.self)
                          var info = stat()
                          guard lstat(path, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFSOCK,
                                unlink(path) == 0 else { return false }
                          return Darwin.bind(fd, address, length) == 0
                      }
                  }
              }) == true,
              listen(fd, 4) == 0 else { close(fd); return false }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: receiverQueue)
        source.setEventHandler { [weak self] in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            var noSignal: Int32 = 1
            guard setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0,
                  let sender = DirectPasteIPC.peerPID(client), let request = Self.readRequest(client) else {
                close(client)
                return
            }
            Task { @MainActor [weak self] in
                defer { close(client) }
                if await self?.handle(request, sender: sender) == true {
                    var posted = DirectPasteIPC.posted
                    _ = Darwin.send(client, &posted, 1, MSG_DONTWAIT)
                }
            }
        }
        source.setCancelHandler { close(fd) }
        listener = source
        source.resume()
        return true
    }

    nonisolated private static func readRequest(_ fd: Int32) -> DirectPasteRequest? {
        var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&ready, 1, 75) == 1 else { return nil }
        var bytes = [UInt8](repeating: 0, count: DirectPasteIPC.maxMessageSize + 1)
        let count = recv(fd, &bytes, bytes.count, MSG_DONTWAIT)
        guard (1...DirectPasteIPC.maxMessageSize).contains(count) else { return nil }
        return try? JSONDecoder().decode(DirectPasteRequest.self, from: Data(bytes.prefix(count)))
    }

    private func handle(_ request: DirectPasteRequest, sender: pid_t) async -> Bool {
        guard sender != request.target, request.target != getpid(),
              let host = NSRunningApplication(processIdentifier: sender), host.bundleIdentifier == DirectPasteIPC.appID,
              host.bundleURL?.resolvingSymlinksInPath().path == hostURL.path else { return false }
        if let hostRequirement {
            var code: SecCode?
            let attributes = [kSecGuestAttributePid as String: NSNumber(value: sender)] as CFDictionary
            guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
                  SecCodeCheckValidity(code, [], hostRequirement) == errSecSuccess else { return false }
        }
        while true {
            let age = ProcessInfo.processInfo.systemUptime - request.sentAt
            guard (0...DirectPasteIPC.requestLifetime).contains(age),
                  NSPasteboard.general.changeCount == request.changeCount,
                  let front = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return false }
            if front == request.target { return sendPaste(to: request.target) }
            guard front == sender else { return false }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    private func sendPaste(to target: pid_t) -> Bool {
        guard CGPreflightPostEventAccess(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == target,
              let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return false }
        source.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitSystemDefinedEvents],
                                                          state: .eventSuppressionStateSuppressionInterval)
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cgAnnotatedSessionEventTap)
        usleep(8_000)
        up.post(tap: .cgAnnotatedSessionEventTap)
        return true
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let helper = PasteHelper()
    app.delegate = helper
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(helper) { app.run() }
}
