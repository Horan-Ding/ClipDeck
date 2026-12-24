// Remote-only target. Reads only this fixture channel and its own NSTextView.
import AppKit

@MainActor final class PasteLatencyReceiver: NSObject, NSApplicationDelegate, NSTextViewDelegate {
    private var window: NSWindow!
    private var text: NSTextView!
    private var timer: Timer?
    private var heartbeatTimer: Timer?
    private var directory: URL!
    private var current: PasteLatencyCommand?
    private var preparing = false
    private var observed = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard Bundle.main.bundleIdentifier == "dev.clipdeck.sandboxreceiver",
              let path = PasteLatencyFiles.option("--channel") else { NSApp.terminate(nil); return }
        directory = URL(fileURLWithPath: path, isDirectory: true)
        let frame = NSRect(x: 180, y: 250, width: 620, height: 280)
        window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "小贴粘贴计时输入框（固定测试内容）"
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: frame.size))
        text = NSTextView(frame: scroll.bounds)
        text.isEditable = true; text.isRichText = true; text.importsGraphics = true; text.delegate = self
        scroll.documentView = text; window.contentView = scroll
        let menu = NSMenu(), item = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        item.submenu = edit; menu.addItem(item); NSApp.mainMenu = menu
        window.makeKeyAndOrderFront(nil); window.makeFirstResponder(text)
        NSApp.activate(ignoringOtherApps: true)
        timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readCommand() }
        }
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.heartbeat() }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(text)
    }

    private func readCommand() {
        guard let command = PasteLatencyFiles.read(PasteLatencyCommand.self, in: directory, name: "command.json"),
              command.index != current?.index,
              command.fixture.hasPrefix("XT-LATENCY-" + command.run + "-"),
              ["text", "image", "cancelClipboard", "cancelReopen", "reopenAfterPaste"].contains(command.kind) else { return }
        preparing = true
        text.string = ""
        text.setSelectedRange(NSRange(location: 0, length: 0))
        current = command; observed = false
        preparing = false
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("observation.json"))
        try? PasteLatencyFiles.write(PasteLatencyReady(index: command.index, fixture: command.fixture,
                                                      pid: ProcessInfo.processInfo.processIdentifier),
                                    in: directory, name: "ready.json")
        heartbeat()
    }

    func textDidChange(_ notification: Notification) {
        // Record before inspecting the content or doing file I/O. Both
        // processes use the same host's monotonic uptime clock.
        let timestamp = PasteLatencyFiles.now()
        guard !preparing, !observed, let command = current else { return }
        observed = true
        var attachments = 0
        text.textStorage?.enumerateAttribute(.attachment,
            in: NSRange(location: 0, length: text.textStorage?.length ?? 0)) { value, _, _ in
                if value is NSTextAttachment { attachments += 1 }
            }
        let expected = command.kind == "image" ? attachments == 1 : text.string == command.fixture
        let result = PasteLatencyObservation(index: command.index, fixture: command.fixture,
                                            observedUptimeNanoseconds: timestamp,
                                            expectedContentReceived: expected,
                                            textLength: text.string.count, attachmentCount: attachments)
        try? PasteLatencyFiles.write(result, in: directory, name: "observation.json")
        heartbeat()
    }

    private func heartbeat() {
        guard let command = current else { return }
        try? PasteLatencyFiles.write(PasteLatencyHeartbeat(index: command.index, fixture: command.fixture,
            uptimeNanoseconds: PasteLatencyFiles.now(), empty: text.string.isEmpty),
            in: directory, name: "heartbeat.json")
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate(); heartbeatTimer?.invalidate()
    }
}

@main struct PasteLatencyReceiverMain {
    @MainActor static func main() {
        let delegate = PasteLatencyReceiver(), app = NSApplication.shared
        app.setActivationPolicy(.regular); app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
