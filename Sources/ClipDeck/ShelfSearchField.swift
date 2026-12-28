import AppKit
import SwiftUI

/// A real AppKit field lets focus and IME composition begin before the next key event.
struct ShelfSearchField: NSViewRepresentable {
    let controller: AppController

    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 12)
        field.textColor = .labelColor
        field.placeholderString = L10n.tr("搜索内容、应用或图片文字")
        field.setAccessibilityLabel(L10n.tr("搜索剪贴板"))
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controller.searchField = field
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != controller.query,
           (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = controller.query
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let controller: AppController
        init(controller: AppController) { self.controller = controller }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            controller.query = field.stringValue
        }
        func controlTextDidBeginEditing(_ notification: Notification) { controller.searchFocused = true }
        func controlTextDidEndEditing(_ notification: Notification) { controller.searchFocused = false }
    }
}
