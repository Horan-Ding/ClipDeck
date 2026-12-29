#if DIRECT_DIST && !APP_STORE
import AppKit
import ApplicationServices
import Carbon
import Darwin
import os

@MainActor enum DirectPasteService {
    private static let log = Logger(subsystem: "dev.clipdeck.direct", category: "DirectPaste")

    /// `AXIsProcessTrusted()` reflects System Settings changes live without requiring an app restart.
    static var isAuthorized: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    static func requestAccess(prompt: Bool = true) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        if !trusted {
            log.info("Accessibility permission not granted; prompted user")
        }
        return trusted
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func postPaste(to target: pid_t) -> Bool {
        guard isAuthorized,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == target,
              let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            return false
        }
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
#endif
