import AppKit
import SwiftUI

extension AppController {
    func toggleStack() {
        if pasteStack.isActive { stopStack(); return }
        guard requirePaidFeature() else { return }
        pasteStack.isActive = true
        if store.isDemo && pasteStack.entries.isEmpty {
            for clip in store.clips.prefix(3) {
                if let payload = store.payload(for: clip) { pasteStack.append(clip, payload: payload) }
            }
        }
        hideShelf()
        if stackWindow == nil {
            let window = PasteStackPanel(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
            window.title = L10n.tr("粘贴栈"); window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.level = .floating; window.isFloatingPanel = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.isMovableByWindowBackground = true; window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PasteStackView(controller: self))
            window.onClose = { [weak self] in self?.stopStack() }
            stackWindow = window
        }
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main {
            stackWindow?.setFrame(NSRect(x: screen.visibleFrame.maxX - 336, y: screen.visibleFrame.maxY - 494,
                                        width: 320, height: 480), display: true)
        }
        stackWindow?.orderFrontRegardless()
    }

    func stopStack() {
        pasteStack.isActive = false
        stackWindow?.orderOut(nil)
    }

    @discardableResult func consumeStack(to pasteboard: NSPasteboard = .general) -> Bool {
        guard commerce.allowsPaidFeatures else { stopStack(); pasteStack.clear(); return false }
        let next = pasteStack.next
        return pasteStack.consume { payload in
            var value = payload
            if UserDefaults.standard.bool(forKey: "alwaysPlainText"), let next, [.text, .link, .color].contains(next.clip.kind) {
                value = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue,
                                                                  data: Data(ClipboardCapture.plainText(in: payload, fallback: next.clip.text).utf8))]])
            }
            let result = ClipboardCapture.write(value, to: pasteboard)
            if result {
                acknowledgeOwnClipboardChange(on: pasteboard)
                if let next { recordCopiedClips([next.clip]) }
            }
            return result
        }
    }
}
