import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class CardEditorSession {
    var text: NSAttributedString
    var label: String
    var error: String?
    let title: String
    @ObservationIgnored let originalText: NSAttributedString
    @ObservationIgnored let originalLabel: String
    @ObservationIgnored var onSave: (NSAttributedString, String) -> Bool
    @ObservationIgnored var close: () -> Void = {}
    @ObservationIgnored weak var textView: NSTextView?

    init(title: String, text: NSAttributedString, label: String,
         onSave: @escaping (NSAttributedString, String) -> Bool) {
        self.title = title; self.text = text; self.label = label
        originalText = text; originalLabel = label; self.onSave = onSave
    }
    var changed: Bool { label != originalLabel || !text.isEqual(to: originalText) }
    func toggleTrait(_ trait: NSFontTraitMask) {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        let range = textView.selectedRange()
        let font = range.location < textView.textStorage?.length ?? 0
            ? textView.textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
            : textView.typingAttributes[.font] as? NSFont
        let manager = NSFontManager.shared
        let previousTarget = manager.target
        manager.target = textView
        defer { manager.target = previousTarget }
        let selected = font ?? NSFont.systemFont(ofSize: 14)
        manager.setSelectedFont(selected, isMultiple: false)
        let item = NSMenuItem(); item.tag = Int(trait.rawValue)
        if manager.traits(of: selected).contains(trait) { manager.removeFontTrait(item) }
        else { manager.addFontTrait(item) }
    }
    @discardableResult func save() -> Bool {
        guard !text.string.isEmpty else { error = L10n.tr("内容不能为空。"); return false }
        if onSave(text, label) { return true }
        error = L10n.tr("保存失败，修改仍保留在编辑器中。")
        return false
    }
}

struct CardEditorView: View {
    @Bindable var session: CardEditorSession
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("给内容加一个标签", text: $session.label).textFieldStyle(.plain)
                Spacer()
                Button { session.toggleTrait(.boldFontMask) } label: { Image(systemName: "bold") }
                    .keyboardShortcut("b", modifiers: .command)
                Button { session.toggleTrait(.italicFontMask) } label: { Image(systemName: "italic") }
                    .keyboardShortcut("i", modifiers: .command)
            }
            .padding(16)
            Divider()
            RichTextEditor(session: session)
            Divider()
            HStack {
                if let error = session.error { Text(error).font(.caption).foregroundStyle(.red) }
                Spacer()
                Button("取消") { session.close() }.keyboardShortcut(.cancelAction)
                Button("保存") { if session.save() { session.close() } }
                    .keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
            }.padding(16)
        }
        .frame(minWidth: 520, minHeight: 360)
    }
}

struct RichTextEditor: NSViewRepresentable {
    let session: CardEditorSession
    func makeCoordinator() -> Coordinator { Coordinator(session: session) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        let text = InitialEditorTextView()
        text.isRichText = true
        text.allowsUndo = true
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width: 20, height: 20)
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.textStorage?.setAttributedString(session.text)
        text.delegate = context.coordinator
        text.setAccessibilityLabel(L10n.tr("编辑卡片内容"))
        scroll.documentView = text
        session.textView = text
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {}
    final class Coordinator: NSObject, NSTextViewDelegate {
        let session: CardEditorSession
        init(session: CardEditorSession) { self.session = session }
        func textDidChange(_ notification: Notification) {
            if let text = notification.object as? NSTextView { session.text = NSAttributedString(attributedString: text.attributedString()) }
        }
    }
}

final class CardEditorWindow: NSWindow, NSWindowDelegate {
    var session: CardEditorSession?
    var onClose: (() -> Void)?
    private var focusedEditor = false
    func focusEditorWhenReady(_ textView: NSTextView) {
        guard !focusedEditor else { return }
        DispatchQueue.main.async { [weak self, weak textView] in
            guard let self, let textView, !self.focusedEditor, self.isKeyWindow else { return }
            self.focusedEditor = self.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))
        }
    }
    func windowDidBecomeKey(_ notification: Notification) {
        if let textView = session?.textView { focusEditorWhenReady(textView) }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let session, session.changed else { return true }
        confirmClose { [weak self] close in if close { self?.close() } }
        return false
    }
    func confirmClose(_ completion: @escaping (Bool) -> Void) {
        guard let session, session.changed else { completion(true); return }
        guard attachedSheet == nil else { completion(false); return }
        let alert = NSAlert()
        alert.messageText = L10n.tr("保存更改？")
        alert.informativeText = L10n.tr("尚未保存的编辑会在关闭后丢失。")
        alert.addButton(withTitle: L10n.tr("保存"))
        alert.addButton(withTitle: L10n.tr("不保存"))
        alert.addButton(withTitle: L10n.tr("取消"))
        alert.beginSheetModal(for: self) { [weak session] response in
            if response == .alertFirstButtonReturn { completion(session?.save() == true) }
            else { completion(response == .alertSecondButtonReturn) }
        }
    }
    override func close() { super.close(); onClose?() }
}

final class InitialEditorTextView: NSTextView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? CardEditorWindow)?.focusEditorWhenReady(self)
    }
}
