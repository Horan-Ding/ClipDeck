// Remote-only sandbox/control experiment. No cloud container, real history or clipboard monitor.
import AppKit
import ApplicationServices
import Carbon

@MainActor final class SandboxProbeDelegate: NSObject, NSApplicationDelegate {
    let controller = AppController(demo: true)
    var report: [String: Any] = [:]
    var reportURL: URL!
    var run = ""
    var args: [String] = []
    var savedClipboard: [[PasteRepresentation]]?

    func option(_ key: String) -> String? {
        guard let i = args.firstIndex(of: key), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
    }
    func writeReport() {
        report["finishedAt"] = ISO8601DateFormatter().string(from: .now)
        report["accessibilityTrusted"] = AXIsProcessTrusted()
        report["postEventPreflight"] = CGPreflightPostEventAccess()
        report["listenEventPreflight"] = CGPreflightListenEventAccess()
        if let bytes = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? bytes.write(to: reportURL, options: .atomic)
        }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        args = CommandLine.arguments
        run = option("--run") ?? UUID().uuidString
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("XiaotieSandboxFeasibility", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        reportURL = root.appendingPathComponent(run + ".json")
        report = ["run": run, "mode": option("--mode") ?? "baseline", "pid": ProcessInfo.processInfo.processIdentifier,
                  "home": NSHomeDirectory(), "bundleID": Bundle.main.bundleIdentifier ?? "", "startedAt": ISO8601DateFormatter().string(from: .now)]
        Task { await execute(root: root) }
    }
    func productionPayload(_ text: String) -> PastePayload {
        PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]])
    }
    func execute(root: URL) async {
        for _ in 0..<150 where !controller.store.ready { try? await Task.sleep(for: .milliseconds(20)) }
        controller.start()
        report["hotkeyStatus"] = controller.hotkeyStatus
        report["stackHotkeyStatus"] = controller.stackHotkeyStatus

        let pb = NSPasteboard.withUniqueName()
        let payload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("sandbox 原始文字".utf8)),
                                            PasteRepresentation(type: NSPasteboard.PasteboardType.rtf.rawValue, data: Data("{\\rtf1\\ansi sandbox}".utf8))]])
        report["namedPasteboardWrite"] = ClipboardCapture.write(payload, to: pb)
        report["namedPasteboardRead"] = ClipboardCapture.read(pb, source: nil)?.payload == payload
        var imageCapture: CapturedClip?
        if let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            for x in 0..<2 { for y in 0..<2 { bitmap.setColor(.systemBlue, atX: x, y: y) } }
            if let png = bitmap.representation(using: .png, properties: [:]) {
                let imagePayload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]])
                report["namedImagePasteboardWrite"] = ClipboardCapture.write(imagePayload, to: pb)
                imageCapture = ClipboardCapture.read(pb, source: nil)
                report["namedImageCapture"] = imageCapture?.kind == .image && imageCapture?.payload == imagePayload
                    && imageCapture?.thumbnail != nil && imageCapture?.imageWidth == 2 && imageCapture?.imageHeight == 2
            }
        }
        report["namedImageCapture"] = report["namedImageCapture"] ?? false
        let own = root.appendingPathComponent("own-file.txt")
        do { try Data("owned fixture".utf8).write(to: own); report["ownContainerReadWrite"] = try Data(contentsOf: own) == Data("owned fixture".utf8) }
        catch { report["ownContainerReadWrite"] = false }
        let persistent = ClipStore(directory: root.appendingPathComponent("Library"), cloudOptions: CloudSyncOptions(migrateLegacy: false))
        for _ in 0..<150 where !persistent.ready && persistent.errorMessage == nil { try? await Task.sleep(for: .milliseconds(20)) }
        var persistedImageID: String?
        if persistent.ready {
            _ = persistent.insert(CapturedClip(payload: productionPayload("sandbox sqlite fixture"), kind: .text, text: "sandbox sqlite fixture", sourceName: "Sandbox Test", sourceBundleID: "dev.clipdeck.sandboxcheck"), userInitiated: true)
            report["productionCoreDataWrite"] = persistent.clips.contains { $0.text == "sandbox sqlite fixture" }
            if let imageCapture { persistedImageID = persistent.insert(imageCapture, userInitiated: true) }
        } else { report["productionCoreDataWrite"] = false; report["storeError"] = persistent.errorMessage ?? "not ready" }
        try? persistent.close()
        let reopened = ClipStore(directory: root.appendingPathComponent("Library"), cloudOptions: CloudSyncOptions(migrateLegacy: false))
        for _ in 0..<150 where !reopened.ready && reopened.errorMessage == nil { try? await Task.sleep(for: .milliseconds(20)) }
        report["productionCoreDataReopen"] = reopened.ready && reopened.clips.contains { $0.text == "sandbox sqlite fixture" }
        if let id = persistedImageID, let clip = reopened.clips.first(where: { $0.id == id }), let imageCapture {
            let restored = reopened.payload(for: clip)
            report["productionImageReopen"] = clip.kind == .image && restored == imageCapture.payload && clip.thumbnail != nil
            report["namedImageRestore"] = ClipboardCapture.write(restored ?? PastePayload(items: []), to: pb)
                && ClipboardCapture.read(pb, source: nil)?.payload == imageCapture.payload
        } else { report["productionImageReopen"] = false; report["namedImageRestore"] = false }
        pb.releaseGlobally()
        try? reopened.close()
        if let fixture = option("--fixture") {
            let url = URL(fileURLWithPath: fixture)
            report["externalFileExistsViaRawPath"] = FileManager.default.fileExists(atPath: fixture)
            do { _ = try Data(contentsOf: url); report["externalFileReadViaRawPath"] = true }
            catch { report["externalFileReadViaRawPath"] = false; report["externalFileErrorCode"] = (error as NSError).code }
        }
        let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                    eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue), callback: { _, _, event, _ in Unmanaged.passUnretained(event) }, userInfo: nil)
        report["rawActiveSessionTapCreated"] = tap != nil
        if let tap { CFMachPortInvalidate(tap) }
        controller.toggleStack()
        report["productionStackAutomatic"] = false
        controller.stopStack()
        if option("--mode") == "filepanel", let fixture = option("--fixture") {
            let panel = NSOpenPanel()
            panel.title = "选择 outside-fixture.txt 验证文件权限"
            panel.prompt = "验证只读权限"
            panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
            panel.directoryURL = URL(fileURLWithPath: fixture).deletingLastPathComponent()
            NSApp.activate(ignoringOtherApps: true)
            if panel.runModal() == .OK, let url = panel.url,
               url.standardizedFileURL == URL(fileURLWithPath: fixture).standardizedFileURL {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    report["userSelectedFileReadable"] = try Data(contentsOf: url) == Data("XIAOTIE_SANDBOX_FILE_FIXTURE\n".utf8)
                    let bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
                    try bookmark.write(to: root.appendingPathComponent("file.bookmark"), options: .atomic)
                    report["securityScopedBookmarkCreated"] = true
                } catch { report["securityScopedBookmarkCreated"] = false; report["bookmarkErrorCode"] = (error as NSError).code }
            } else { report["userSelectedFileReadable"] = false }
        }
        if option("--mode") == "bookmark" {
            do {
                let bytes = try Data(contentsOf: root.appendingPathComponent("file.bookmark"))
                var stale = false
                let url = try URL(resolvingBookmarkData: bytes, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                report["bookmarkReadableAfterRelaunch"] = try Data(contentsOf: url) == Data("XIAOTIE_SANDBOX_FILE_FIXTURE\n".utf8)
                report["bookmarkStale"] = stale
            } catch { report["bookmarkReadableAfterRelaunch"] = false; report["bookmarkErrorCode"] = (error as NSError).code }
        }
        writeReport()
        if option("--mode") == "exercise", let text = option("--receiver"), let pid = Int32(text),
           let receiver = NSRunningApplication(processIdentifier: pid), receiver.bundleIdentifier == "dev.clipdeck.sandboxreceiver" {
            let general = NSPasteboard.general
            let items = general.pasteboardItems ?? []
            if items.contains(where: { item in item.types.contains { ClipboardCapture.privateTypes.contains($0.rawValue) } }) {
                report["pasteExerciseSkipped"] = "Clipboard declares private/transient contents"
            } else {
                savedClipboard = items.map { item in item.types.compactMap { type in item.data(forType: type).map { PasteRepresentation(type: type.rawValue, data: $0) } } }
                let marker = "XIAOTIE_SANDBOX_PRODUCTION_" + run
                if let id = controller.store.insert(CapturedClip(payload: productionPayload(marker), kind: .text, text: marker, sourceName: "Sandbox Test", sourceBundleID: "dev.clipdeck.sandboxcheck"), userInitiated: true),
                   let clip = controller.store.clips.first(where: { $0.id == id }) {
                    _ = receiver.activate(options: [])
                    try? await Task.sleep(for: .milliseconds(350))
                    controller.showShelf()
                    try? await Task.sleep(for: .milliseconds(400))
                    controller.copySelectionAndDismiss([clip])
                    try? await Task.sleep(for: .seconds(1))
                    report["productionPasteAttempted"] = true
                }
                controller.hideShelf(restoreFocus: false)
                _ = receiver.activate(options: [])
                try? await Task.sleep(for: .milliseconds(350))
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                    _ = general.clearContents(); _ = general.setString("XIAOTIE_SANDBOX_RAW_" + run, forType: .string)
                    if let source = CGEventSource(stateID: .hidSystemState),
                       let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
                       let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) {
                        down.flags = .maskCommand; up.flags = .maskCommand
                        down.postToPid(pid); up.postToPid(pid)
                        report["rawTargetedPasteAttempted"] = true
                    }
                } else { report["rawTargetedPasteAttempted"] = false }
                try? await Task.sleep(for: .seconds(1))
                if let savedClipboard { _ = ClipboardCapture.write(PastePayload(items: savedClipboard), to: general) }
                savedClipboard = nil
            }
        }
        if args.contains("--request-accessibility") {
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }
        writeReport()
        if args.contains("--watch-hotkey") {
            let until = Date.now.addingTimeInterval(120)
            var observedShelf = false
            while Date.now < until {
                observedShelf = observedShelf || controller.presentationWindow?.title == "小贴 剪贴板"
                report["shelfVisibleDuringHotkeyWatch"] = observedShelf
                writeReport()
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        NSApp.terminate(nil)
    }
    func applicationWillTerminate(_ notification: Notification) {
        controller.stopStack(); try? controller.store.close()
        if let savedClipboard { _ = ClipboardCapture.write(PastePayload(items: savedClipboard), to: .general) }
    }
}

@main struct SandboxFeasibility {
    @MainActor static func main() {
        let delegate = SandboxProbeDelegate()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory); app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
