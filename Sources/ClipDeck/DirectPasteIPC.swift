#if (DIRECT_DIST && !APP_STORE) || DIRECT_PASTE_HELPER
import AppKit
import Darwin
#if DIRECT_DIST && !APP_STORE
import os
#endif

struct DirectPasteRequest: Codable {
    let target: pid_t
    let changeCount: Int
    let sentAt: TimeInterval
}

enum DirectPasteIPC {
    static let appID = "dev.clipdeck.direct"
    static let helperID = "dev.clipdeck.direct.helper"
    static let helperLocation = "Contents/Library/LoginItems/小贴直贴助手.app"
    static let maxMessageSize = 256
    static let requestLifetime: TimeInterval = 0.22
    static let posted: UInt8 = 1

    static func withAddress<T>(_ action: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("xiaotie-direct-paste.sock")
        var address = sockaddr_un()
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        let length = 2 + bytes.count
        address.sun_len = UInt8(length)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            bytes.withUnsafeBytes { buffer.copyBytes(from: $0) }
        }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { action($0, socklen_t(length)) }
        }
    }

    static func peerPID(_ fd: Int32) -> pid_t? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { return nil }
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout.size(ofValue: pid))
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, pid > 0 else { return nil }
        return pid
    }

    static func helperURL(in app: URL) -> URL {
        app.appendingPathComponent(helperLocation, isDirectory: true).resolvingSymlinksInPath()
    }
}
#endif

#if DIRECT_DIST && !APP_STORE
@MainActor enum DirectPasteClient {
    static func runningHelper() -> NSRunningApplication? {
        guard Bundle.main.bundleIdentifier == DirectPasteIPC.appID else { return nil }
        let expected = DirectPasteIPC.helperURL(in: Bundle.main.bundleURL)
        return NSRunningApplication.runningApplications(withBundleIdentifier: DirectPasteIPC.helperID)
            .first { !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == expected.path }
    }

    static func startHelper() {
        let log = Logger(subsystem: DirectPasteIPC.appID, category: "DirectPaste")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: DirectPasteIPC.helperURL(in: Bundle.main.bundleURL), configuration: configuration) { _, error in
            if let error { log.error("Direct paste helper could not start: \(error.localizedDescription)") }
        }
    }

    static func request(helper: NSRunningApplication, target: pid_t, changeCount: Int) async -> Bool {
        guard !helper.isTerminated else { return false }
        let helperPID = helper.processIdentifier
        let message = DirectPasteRequest(target: target, changeCount: changeCount,
                                         sentAt: ProcessInfo.processInfo.systemUptime)
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInteractive).async {
                continuation.resume(returning: send(message, to: helperPID))
            }
        }
    }

    nonisolated private static func send(_ message: DirectPasteRequest, to helperPID: pid_t) -> Bool {
        guard let data = try? JSONEncoder().encode(message), data.count <= DirectPasteIPC.maxMessageSize else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              DirectPasteIPC.withAddress({ connect(fd, $0, $1) }) == 0,
              DirectPasteIPC.peerPID(fd) == helperPID else { return false }
        var noSignal: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0,
              data.withUnsafeBytes({ Darwin.send(fd, $0.baseAddress, $0.count, 0) }) == data.count,
              shutdown(fd, SHUT_WR) == 0 else { return false }
        // Wait off the main thread until the helper posts the event or gives up.
        var reply = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let remaining = message.sentAt + DirectPasteIPC.requestLifetime + 0.03 - ProcessInfo.processInfo.systemUptime
        guard remaining > 0, poll(&reply, 1, Int32(remaining * 1000)) == 1 else { return false }
        var result: UInt8 = 0
        return recv(fd, &result, 1, MSG_DONTWAIT) == 1 && result == DirectPasteIPC.posted
    }
}
#endif
