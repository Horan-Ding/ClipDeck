// Remote-only production-path benchmark. Never starts clipboard monitoring,
// registers global hotkeys, reads existing clipboard data, or connects iCloud.
import AppKit
import ApplicationServices
import Carbon

private enum PasteLatencyFailure: String, Error {
    case invalidArguments, noEventPostingPermission, receiverUnavailable, storeUnavailable
    case focusUnavailable, receiverNotReady, fixtureUnavailable, eventUnavailable
    case returnNotHandled, insertionNotReceived, wrongContent, cancelledOperationInserted
    case exitAnimationMissing
}

/// Inspect only this sender's own window metadata, never desktop pixels or
/// another app's window. WindowServer bounds verify the visible slide itself.
@MainActor private final class PasteLatencyMotionProbe {
    private let window: NSWindow
    private var timer: Timer?
    private(set) var samples: [[String: Any]] = []
    init(window: NSWindow) { self.window = window }
    func start() {
        record()
        timer = Timer.scheduledTimer(withTimeInterval: 0.008, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.record() }
        }
    }
    func stop() { timer?.invalidate(); timer = nil; record() }
    private func record() {
        let time = PasteLatencyFiles.now()
        let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber)) as? [[String: Any]]
        let info = list?.first
        let bounds = (info?[kCGWindowBounds as String] as? NSDictionary)
            .flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
        var row: [String: Any] = ["uptime": time, "visible": window.isVisible,
                                 "onScreen": info?[kCGWindowIsOnscreen as String] as? Bool ?? false]
        if let bounds { row["x"] = Double(bounds.minX); row["y"] = Double(bounds.minY) }
        samples.append(row)
    }
    func summary(textAt: UInt64) -> [String: Any] {
        let initial = samples.first { $0["x"] != nil && $0["y"] != nil }
        let x = initial?["x"] as? Double ?? 0, y = initial?["y"] as? Double ?? 0
        func moved(_ row: [String: Any]) -> Bool {
            guard let px = row["x"] as? Double, let py = row["y"] as? Double else { return false }
            return abs(px - x) > 1 || abs(py - y) > 1
        }
        let atText = samples.last { ($0["uptime"] as? UInt64 ?? .max) <= textAt }
        let movement = samples.filter { $0["onScreen"] as? Bool == true && moved($0) }
        let first = movement.first?["uptime"] as? UInt64
        let last = movement.last?["uptime"] as? UInt64
        let positions = Set(movement.map { "\($0["x"] ?? 0),\($0["y"] ?? 0)" })
        return ["hidesOnDeactivate": window.hidesOnDeactivate,
                "visibleWhenTextChanged": atText?["visible"] as? Bool == true && atText?["onScreen"] as? Bool == true,
                "stationaryWhenTextChanged": atText.map { !moved($0) } ?? false,
                "firstVisibleMovementAfterText": first.map { $0 >= textAt } ?? false,
                "visibleMovingPositions": positions.count,
                "visibleMotionMilliseconds": first != nil && last != nil ? Double(last! - first!) / 1_000_000 : 0,
                "finallyHidden": !window.isVisible]
    }
}

@MainActor final class PasteLatencySender: NSObject, NSApplicationDelegate {
    private let controller = AppController(demo: true)
    private var directory: URL!
    private var receiver: NSRunningApplication!
    private var run = ""
    private var variant = ""
    private var monitor: Any?
    private var current: PasteLatencyCommand?
    private var returnHandledAt: UInt64?
    private var returnPostedAt: UInt64?
    private var returnWasHandled = false
    private var lastOwnClipboardChange: Int?
    private var rows: [[String: Any]] = []
    private var report: [String: Any] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard Bundle.main.bundleIdentifier == "dev.clipdeck.sandboxcheck",
              let channel = PasteLatencyFiles.option("--channel"),
              let run = PasteLatencyFiles.option("--run"),
              run.range(of: "^[a-zA-Z0-9-]{1,64}$", options: .regularExpression) != nil,
              let variant = PasteLatencyFiles.option("--variant"), ["baseline", "candidate"].contains(variant),
              let receiverValue = PasteLatencyFiles.option("--receiver"), let pid = Int32(receiverValue),
              let target = NSRunningApplication(processIdentifier: pid),
              target.bundleIdentifier == "dev.clipdeck.sandboxreceiver" else {
            NSApp.terminate(nil); return
        }
        self.run = run; self.variant = variant; directory = URL(fileURLWithPath: channel, isDirectory: true)
        receiver = target
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        report = ["run": run, "variant": variant, "startedAt": ISO8601DateFormatter().string(from: .now),
                  "bundleID": Bundle.main.bundleIdentifier ?? "", "accessibilityTrusted": AXIsProcessTrusted(),
                  "eventPostingAllowed": CGPreflightPostEventAccess(),
                  "clipboardOriginalRead": false, "clipboardMonitorStarted": false,
                  "globalHotkeyRegistered": false, "cloudConnected": controller.store.cloudConfigured,
                  "reduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                  "measurement": "actual targeted Return received immediately before production handleKey -> target NSTextView.textDidChange; same-host monotonic uptime",
                  "target": "dev.clipdeck.sandboxreceiver", "expectedTextSamples": 20,
                  "expectedImageSamples": 3, "expectedCancellationSamples": 2,
                  "expectedReopenAfterPasteSamples": 1]
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.current != nil, self.returnHandledAt == nil,
                      [36, 76].contains(event.keyCode), self.controller.presentationWindow?.isKeyWindow == true else { return event }
                self.returnHandledAt = PasteLatencyFiles.now()
                self.returnWasHandled = self.controller.handleKey(event)
                self.lastOwnClipboardChange = NSPasteboard.general.changeCount
                if self.current?.kind == "cancelClipboard" {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("XT-LATENCY-CANCELLED-" + self.run, forType: .string)
                    self.lastOwnClipboardChange = NSPasteboard.general.changeCount
                } else if self.current?.kind == "cancelReopen" {
                    self.controller.showShelf(resetSelection: false)
                }
                return self.returnWasHandled ? nil : event
            }
        }
        Task { await execute() }
    }

    private func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    private func waitFor(_ seconds: TimeInterval, _ test: () -> Bool) async -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < end {
            if test() { return true }
            await pause(10)
        }
        return test()
    }

    private func execute() async {
        do {
            guard CGPreflightPostEventAccess() else { throw PasteLatencyFailure.noEventPostingPermission }
            guard await waitFor(4, { controller.store.ready }) else { throw PasteLatencyFailure.storeUnavailable }
            for index in 0..<26 {
                let kind = index < 20 ? "text" : index < 23 ? "image" : index == 23 ? "cancelClipboard" : index == 24 ? "cancelReopen" : "reopenAfterPaste"
                let fixture = "XT-LATENCY-\(run)-\(kind)-\(index)"
                let command = PasteLatencyCommand(run: run, index: index, kind: kind, fixture: fixture)
                try await sample(command)
            }
            report["passed"] = true
        } catch {
            report["passed"] = false
            report["failure"] = (error as? PasteLatencyFailure)?.rawValue ?? "fixture-or-file-operation-failed"
        }
        report["samples"] = rows
        for kind in ["text", "image"] {
            let values = rows.filter { $0["kind"] as? String == kind }.compactMap { $0["handledToTextMilliseconds"] as? Double }.sorted()
            if !values.isEmpty {
                report[kind + "Statistics"] = ["count": values.count, "medianMilliseconds": values[values.count / 2],
                    "p95Milliseconds": values[min(values.count - 1, Int(ceil(Double(values.count) * 0.95)) - 1)],
                    "minimumMilliseconds": values[0], "maximumMilliseconds": values[values.count - 1]]
            }
        }
        report["finishedAt"] = ISO8601DateFormatter().string(from: .now)
        writeReport()
        cleanup()
        NSApp.terminate(nil)
    }

    private func sample(_ command: PasteLatencyCommand) async throws {
        guard !receiver.isTerminated, receiver.bundleIdentifier == "dev.clipdeck.sandboxreceiver" else {
            throw PasteLatencyFailure.receiverUnavailable
        }
        guard receiver.activate(options: []) else { throw PasteLatencyFailure.focusUnavailable }
        guard await waitFor(2, { NSWorkspace.shared.frontmostApplication?.processIdentifier == receiver.processIdentifier }) else {
            throw PasteLatencyFailure.focusUnavailable
        }
        try PasteLatencyFiles.write(command, in: directory, name: "command.json")
        guard await waitFor(2, {
            guard let ready = PasteLatencyFiles.read(PasteLatencyReady.self, in: directory, name: "ready.json") else { return false }
            return ready.index == command.index && ready.fixture == command.fixture && ready.pid == receiver.processIdentifier
        }) else { throw PasteLatencyFailure.receiverNotReady }
        await pause(70)
        let clip = try makeClip(command)
        controller.showShelf()
        await pause(420)
        controller.choose(clip); controller.searchFocused = false
        guard let shelf = controller.presentationWindow else { throw PasteLatencyFailure.focusUnavailable }
        guard controller.presentationWindow?.isKeyWindow == true,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier else {
            throw PasteLatencyFailure.focusUnavailable
        }
        current = command; returnHandledAt = nil; returnPostedAt = nil; returnWasHandled = false
        let motion = PasteLatencyMotionProbe(window: shelf)
        motion.start()
        defer { motion.stop() }
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Return), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Return), keyDown: false) else {
            throw PasteLatencyFailure.eventUnavailable
        }
        returnPostedAt = PasteLatencyFiles.now()
        down.postToPid(ProcessInfo.processInfo.processIdentifier)
        up.postToPid(ProcessInfo.processInfo.processIdentifier)
        guard await waitFor(1, { returnHandledAt != nil }), let handled = returnHandledAt,
              let posted = returnPostedAt, returnWasHandled else { throw PasteLatencyFailure.returnNotHandled }
        var row: [String: Any] = ["index": command.index, "kind": command.kind, "fixture": command.fixture,
                                 "actualReturnObserved": true, "returnHandlerHandled": true,
                                 "postedToHandledMilliseconds": Double(handled - posted) / 1_000_000]
        if command.kind.hasPrefix("cancel") {
            await pause(1_000)
            let observation = PasteLatencyFiles.read(PasteLatencyObservation.self, in: directory, name: "observation.json")
            let heartbeat = PasteLatencyFiles.read(PasteLatencyHeartbeat.self, in: directory, name: "heartbeat.json")
            let fresh = heartbeat.map { $0.index == command.index && $0.fixture == command.fixture &&
                PasteLatencyFiles.now() - $0.uptimeNanoseconds < 600_000_000 && $0.empty } ?? false
            row["noInsertion"] = observation == nil && fresh
            rows.append(row); writeReport()
            guard observation == nil, fresh else { throw PasteLatencyFailure.cancelledOperationInserted }
            if command.kind == "cancelReopen" { controller.hideShelf(restoreFocus: false); await pause(300) }
        } else {
            guard await waitFor(2, {
                let observation = PasteLatencyFiles.read(PasteLatencyObservation.self, in: directory, name: "observation.json")
                return observation?.index == command.index && observation?.fixture == command.fixture
            }), let observation = PasteLatencyFiles.read(PasteLatencyObservation.self, in: directory, name: "observation.json") else {
                rows.append(row); throw PasteLatencyFailure.insertionNotReceived
            }
            guard observation.expectedContentReceived, observation.observedUptimeNanoseconds >= handled else {
                rows.append(row); throw PasteLatencyFailure.wrongContent
            }
            row["handledToTextMilliseconds"] = Double(observation.observedUptimeNanoseconds - handled) / 1_000_000
            row["postedToTextMilliseconds"] = Double(observation.observedUptimeNanoseconds - posted) / 1_000_000
            row["expectedContentReceived"] = true
            row["attachmentCount"] = observation.attachmentCount
            if command.kind == "reopenAfterPaste" {
                controller.showShelf(resetSelection: false)
                await pause(450)
                let visible = shelf.isVisible && shelf.isKeyWindow
                row["reopenedShelfStillVisible"] = visible
                guard visible else { rows.append(row); writeReport(); throw PasteLatencyFailure.exitAnimationMissing }
                controller.hideShelf(restoreFocus: false)
                await pause(300)
            } else {
                guard await waitFor(1, { !shelf.isVisible }) else { throw PasteLatencyFailure.exitAnimationMissing }
                motion.stop()
                let animation = motion.summary(textAt: observation.observedUptimeNanoseconds)
                row["animation"] = animation
                if command.index == 0 { row["windowServerTimeline"] = motion.samples }
                if variant == "candidate", !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    let smooth = animation["hidesOnDeactivate"] as? Bool == false &&
                        animation["visibleWhenTextChanged"] as? Bool == true &&
                        animation["stationaryWhenTextChanged"] as? Bool == true &&
                        animation["firstVisibleMovementAfterText"] as? Bool == true &&
                        (animation["visibleMovingPositions"] as? Int ?? 0) >= 3 &&
                        (animation["visibleMotionMilliseconds"] as? Double ?? 0) >= 70 &&
                        animation["finallyHidden"] as? Bool == true
                    guard smooth else { rows.append(row); writeReport(); throw PasteLatencyFailure.exitAnimationMissing }
                }
            }
            rows.append(row); writeReport()
        }
        current = nil
        await pause(100)
    }

    private func makeClip(_ command: PasteLatencyCommand) throws -> Clip {
        let capture: CapturedClip
        if command.kind == "image" {
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { throw PasteLatencyFailure.fixtureUnavailable }
            for x in 0..<8 { for y in 0..<8 { bitmap.setColor(.systemBlue, atX: x, y: y) } }
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw PasteLatencyFailure.fixtureUnavailable }
            capture = CapturedClip(payload: PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]]),
                kind: .image, text: command.fixture, thumbnail: png, sourceName: "Latency Test",
                sourceBundleID: "dev.clipdeck.sandboxcheck", imageWidth: 8, imageHeight: 8)
        } else {
            capture = CapturedClip(payload: PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue,
                data: Data(command.fixture.utf8))]]), kind: .text, text: command.fixture, thumbnail: nil,
                sourceName: "Latency Test", sourceBundleID: "dev.clipdeck.sandboxcheck")
        }
        guard let id = controller.store.insert(capture, userInitiated: true),
              let clip = controller.store.clips.first(where: { $0.id == id }) else { throw PasteLatencyFailure.fixtureUnavailable }
        return clip
    }

    private func writeReport() {
        guard directory != nil else { return }
        var snapshot = report; snapshot["samples"] = rows
        if let bytes = try? JSONSerialization.data(withJSONObject: snapshot, options: [.prettyPrinted, .sortedKeys]) {
            try? bytes.write(to: directory.appendingPathComponent("sender-report.json"), options: .atomic)
        }
    }

    private func cleanup() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        // Clear only a clipboard generation this fixture wrote. Never inspect
        // or save the user's prior clipboard, and never clear a newer change.
        if let expected = lastOwnClipboardChange, NSPasteboard.general.changeCount == expected {
            NSPasteboard.general.clearContents()
        }
        controller.hideShelf(restoreFocus: false)
        try? controller.store.close()
    }

    func applicationWillTerminate(_ notification: Notification) { cleanup() }
}

@main struct PasteLatencySenderMain {
    @MainActor static func main() {
        let delegate = PasteLatencySender(), app = NSApplication.shared
        app.setActivationPolicy(.accessory); app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
