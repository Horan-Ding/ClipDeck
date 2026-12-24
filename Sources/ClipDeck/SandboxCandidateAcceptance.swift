#if SANDBOX_CANDIDATE
// Compiled only into the isolated developer candidate, never normal Debug/Release builds.
import AppKit
import ApplicationServices
import ServiceManagement

@MainActor enum SandboxCandidateAcceptance {
    static var mode: String? { option("--candidate-acceptance") }
    static var usesDemo: Bool { mode == "interactions" || mode == "cloud" }
    static func option(_ name: String) -> String? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: name), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }
    static func startIfRequested(controller: AppController) -> Bool {
        guard let mode else { return false }
        if mode == "cloud" {
            Task { await SandboxCloudAcceptance.run() }
            return true
        }
        Task { await run(mode: mode, controller: controller) }
        return true
    }
    static func send(_ code: CGKeyCode, flags: CGEventFlags = [], to pid: pid_t? = nil) {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return }
        down.flags = flags; up.flags = flags
        if let pid { down.postToPid(pid); up.postToPid(pid) }
        else { down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap) }
    }
    static func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    private static func run(mode: String, controller: AppController) async {
        let name = option("--run") ?? UUID().uuidString
        guard name.range(of: "^[A-Za-z0-9_-]{1,80}$", options: .regularExpression) != nil else { NSApp.terminate(nil); return }
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CandidateAcceptance", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var report: [String: Any] = ["run": name, "mode": mode, "home": NSHomeDirectory(), "bundleID": Bundle.main.bundleIdentifier ?? "",
                                   "cloudConfigured": controller.store.cloudConfigured, "cloudEnabled": controller.store.cloudEnabled,
                                   "accessibilityTrusted": AXIsProcessTrusted(), "hotkeyStatus": controller.hotkeyStatus]
        do {
            for _ in 0..<300 where !controller.store.ready && controller.store.errorMessage == nil { await pause(20) }
            guard controller.store.ready else { throw LibraryTransferError.unavailable }
            if mode == "import" {
                let panel = NSOpenPanel(); panel.title = "选择旧版小贴的完整备份"
                panel.allowedContentTypes = [LibraryArchive.contentType]; panel.allowsMultipleSelection = false
                if let path = option("--archive") { panel.directoryURL = URL(fileURLWithPath: path).deletingLastPathComponent() }
                NSApp.activate(ignoringOtherApps: true)
                guard panel.runModal() == .OK, let url = panel.url else { throw CocoaError(.userCancelled) }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let archive = try LibraryArchive.read(from: url)
                if !controller.store.clips.isEmpty || !controller.store.boards.isEmpty {
                    let alert = NSAlert(); alert.messageText = "备份并替换沙盒验证资料？"
                    alert.informativeText = "当前沙盒版资料会先自动备份，再导入所选记录。正常小贴的原资料库保持保留。"
                    alert.addButton(withTitle: "备份并导入"); alert.addButton(withTitle: "取消")
                    guard alert.runModal() == .alertFirstButtonReturn else { throw CocoaError(.userCancelled) }
                }
                controller.prepareLibraryImport()
                let receipt = try controller.store.importLibrary(archive)
                controller.completeLibraryImport()
                report["backupCreated"] = FileManager.default.fileExists(atPath: receipt.backupURL.path)
                let actual = try controller.store.libraryArchive()
                report["allRecordsMatch"] = actual.records == archive.records
                report["allSettingsMatch"] = actual.settings == archive.settings
                report["sourceArchiveDigest"] = try Data(contentsOf: url).syncDigest
            } else if mode == "interactions" {
                try await interactions(controller: controller, name: name, report: &report)
            } else if mode == "login-register" {
                // Registration is explicitly requested only for this isolated candidate; immediately undone.
                guard SMAppService.mainApp.status != .enabled else { throw CocoaError(.featureUnsupported) }
                try SMAppService.mainApp.register()
                report["loginStatusAfterRegister"] = SMAppService.mainApp.status.rawValue
                report["loginRegistrationAccepted"] = [.enabled, .requiresApproval].contains(SMAppService.mainApp.status)
                try await SMAppService.mainApp.unregister()
                report["loginDisabledAfterTest"] = SMAppService.mainApp.status == .notRegistered
            } else if mode != "readback" { throw CocoaError(.featureUnsupported) }
            if !controller.store.isDemo {
                let archive = try controller.store.libraryArchive()
                report["clips"] = archive.clipCount; report["boards"] = archive.boardCount; report["images"] = archive.imageCount
                report["recordsDigest"] = try archive.recordsDigest(); report["settingsDigest"] = try archive.settingsDigest()
                report["recordingAllowed"] = controller.privacy.allowsRecording
                report["cloudConsent"] = controller.cloudSync.enabled
            }
            report["completed"] = true
        } catch {
            let error = error as NSError
            report["completed"] = false; report["errorDomain"] = error.domain; report["errorCode"] = error.code
            // Localized descriptions can contain source file paths; omit diagnostic content.
        }
        report["finishedAt"] = ISO8601DateFormatter().string(from: .now)
        if let bytes = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? bytes.write(to: root.appendingPathComponent(name + ".json"), options: .atomic)
        }
        NSApp.terminate(nil)
    }

    private static func interactions(controller: AppController, name: String, report: inout [String: Any]) async throws {
        guard controller.store.isDemo, AXIsProcessTrusted(),
              let value = option("--receiver"), let pid = Int32(value),
              let receiver = NSRunningApplication(processIdentifier: pid), receiver.bundleIdentifier == "dev.clipdeck.sandboxreceiver" else { throw CocoaError(.featureUnsupported) }
        let board = NSPasteboard.general
        let items = board.pasteboardItems ?? []
        guard !items.contains(where: { item in item.types.contains { ClipboardCapture.privateTypes.contains($0.rawValue) } }) else { throw CocoaError(.userCancelled) }
        let original = items.map { item in item.types.compactMap { type in item.data(forType: type).map { PasteRepresentation(type: type.rawValue, data: $0) } } }
        defer { controller.stopStack(); controller.hideShelf(restoreFocus: false); _ = ClipboardCapture.write(PastePayload(items: original), to: board) }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        func fixture(_ marker: String) throws -> Clip {
            let payload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(marker.utf8))]])
            guard let id = controller.store.insert(CapturedClip(payload: payload, kind: .text, text: marker, sourceName: "Sandbox Test", sourceBundleID: "dev.clipdeck.sandboxcheck"), userInitiated: true),
                  let clip = controller.store.clips.first(where: { $0.id == id }) else { throw LibraryTransferError.invalidRecord }
            return clip
        }
        let marker = try fixture("XIAOTIE_SANDBOX_PRODUCTION_" + name)
        _ = receiver.activate(options: []); await pause(350)
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw CocoaError(.userCancelled) }
        send(9, flags: [.maskCommand, .maskShift]); await pause(650)
        report["globalShortcutOpenedShelf"] = controller.presentationWindow?.title == "\(AppBrand.name) 剪贴板"
        send(53, to: ownPID); await pause(500)
        report["escapeDismissedShelf"] = controller.presentationWindow?.title != "\(AppBrand.name) 剪贴板"
        report["escapeRestoredReceiverFocus"] = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        _ = receiver.activate(options: []); await pause(200)
        send(9, flags: [.maskCommand, .maskShift]); await pause(550)
        controller.choose(marker); controller.searchFocused = false
        send(36, to: ownPID); await pause(1_100)
        send(9, flags: .maskCommand); await pause(400)
        report["returnDismissedShelf"] = controller.presentationWindow?.title != "\(AppBrand.name) 剪贴板"
        report["returnRestoredReceiverFocus"] = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid

        // The stack stages the next item only when the user requests it.
        let a = try fixture("XIAOTIE_SANDBOX_STACK_A_" + name), b = try fixture("XIAOTIE_SANDBOX_STACK_B_" + name)
        controller.toggleStack(); controller.pasteStack.clear()
        _ = controller.pasteStack.append(a, payload: try payload(controller, a))
        _ = controller.pasteStack.append(b, payload: try payload(controller, b))
        _ = receiver.activate(options: []); await pause(300)
        for _ in 0..<2 {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw CocoaError(.userCancelled) }
            guard controller.consumeStack() else { throw CocoaError(.featureUnsupported) }
            send(9, flags: .maskCommand); await pause(400)
        }
        report["stackConsumedTwo"] = controller.pasteStack.entries.isEmpty
        controller.stopStack()

        if let image = controller.store.clips.first(where: { $0.kind == .image }) {
            _ = receiver.activate(options: []); await pause(200)
            controller.showShelf(); await pause(400)
            controller.choose(image); controller.searchFocused = false
            send(36, to: ownPID); await pause(1_000)
            send(9, flags: .maskCommand); await pause(400)
            report["imageReturnAttempted"] = true
        }
        controller.openSettings(); await pause(400)
        report["settingsOpened"] = controller.presentationWindow?.title == "\(AppBrand.name) 设置"
    }
    private static func payload(_ controller: AppController, _ clip: Clip) throws -> PastePayload {
        guard let payload = controller.store.payload(for: clip) else { throw LibraryTransferError.invalidRecord }
        return payload
    }
}
#endif
