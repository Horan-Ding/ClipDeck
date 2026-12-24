import AppKit
import CryptoKit

@MainActor final class SandboxReceiver: NSObject, NSApplicationDelegate, NSTextViewDelegate {
    var window: NSWindow!
    var text: NSTextView!
    var timer: Timer?
    let args = CommandLine.arguments
    func applicationDidFinishLaunching(_ notification: Notification) {
        let frame = NSRect(x: 180, y: 250, width: 600, height: 270)
        window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "小贴沙盒验收输入框（仅测试内容）"
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: frame.size))
        text = NSTextView(frame: scroll.bounds); text.isEditable = true; text.isRichText = true; text.importsGraphics = true; text.delegate = self
        scroll.documentView = text; window.contentView = scroll
        let menu = NSMenu(); let item = NSMenuItem(); let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        item.submenu = edit; menu.addItem(item); NSApp.mainMenu = menu
        window.makeKeyAndOrderFront(nil); window.makeFirstResponder(text); NSApp.activate(ignoringOtherApps: true)
        write()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in Task { @MainActor in self?.write() } }
    }
    func applicationDidBecomeActive(_ notification: Notification) { window?.makeKeyAndOrderFront(nil); window?.makeFirstResponder(text) }
    func textDidChange(_ notification: Notification) { write() }
    func write() {
        guard args.count == 3, let text else { return }
        let run = args[2], value = text.string
        var attachments = 0
        text.textStorage?.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.textStorage?.length ?? 0)) { attribute, _, _ in
            if attribute is NSTextAttachment { attachments += 1 }
        }
        let a = value.range(of: "XIAOTIE_SANDBOX_STACK_A_" + run), b = value.range(of: "XIAOTIE_SANDBOX_STACK_B_" + run)
        let report: [String: Any] = ["pid": ProcessInfo.processInfo.processIdentifier, "run": run, "length": value.count,
                                   "productionMarkerReceived": value.contains("XIAOTIE_SANDBOX_PRODUCTION_" + run),
                                   "rawMarkerReceived": value.contains("XIAOTIE_SANDBOX_RAW_" + run),
                                   "stackAReceived": a != nil, "stackBReceived": b != nil,
                                   "stackOrderCorrect": a != nil && b != nil && a!.lowerBound < b!.lowerBound,
                                   "imageAttachments": attachments,
                                   "textSHA256": SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()]
        if let bytes = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted]) { try? bytes.write(to: URL(fileURLWithPath: args[1]), options: .atomic) }
    }
}
@main struct ReceiverMain {
    @MainActor static func main() {
        let delegate = SandboxReceiver(); let app = NSApplication.shared
        app.setActivationPolicy(.regular); app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
