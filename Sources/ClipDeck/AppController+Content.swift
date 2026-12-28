import AppKit
import SwiftUI

extension AppController {
    func deleteBoard(_ board: Pinboard) {
        guard let parent = presentationWindow, parent.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = L10n.fmt("删除「%@」？", board.name)
        let count = store.clips.filter { $0.boardIDs.contains(board.id) }.count
        alert.informativeText = L10n.fmt("这个分类有 %lld 项内容。删除后可以使用 ⌘Z 撤销。", count)
        alert.addButton(withTitle: L10n.tr("删除分类及内容"))
        alert.addButton(withTitle: L10n.tr("仅删除分类"))
        alert.addButton(withTitle: L10n.tr("取消"))
        alert.alertStyle = .warning
        alert.beginSheetModal(for: parent) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
            self.switchFilter(.history)
            self.store.removeBoard(board, includingContents: response == .alertFirstButtonReturn)
        }
    }

    func renameClip(_ clip: Clip) {
        guard requirePaidFeature() else { return }
        guard let parent = presentationWindow, parent.attachedSheet == nil else { return }
        choose(clip)
        let alert = NSAlert()
        alert.messageText = L10n.tr("重命名内容")
        alert.informativeText = L10n.tr("标签会显示在卡片上，也可以用来搜索。")
        let field = NSTextField(string: clip.label)
        field.placeholderString = clip.kind.title
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: L10n.tr("保存")); alert.addButton(withTitle: L10n.tr("取消"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: parent) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.store.rename(clip, label: field.stringValue)
        }
    }

    func openEditor(_ clip: Clip? = nil) {
        guard requirePaidFeature() else { return }
        if let editorWindow, editorWindow.isVisible {
            editorWindow.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            return
        }
        if let clip, clip.kind == .image { preview(clip); return }
        if let clip, clip.kind == .file { flash(L10n.tr("文件内容请在原应用中编辑")); return }
        let text = clip.flatMap { item in store.payload(for: item).map { RichTextContent.attributed($0, fallback: item.text) } }
            ?? NSAttributedString(string: "", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        let session = CardEditorSession(title: L10n.tr(clip == nil ? "新建文本" : "编辑内容"), text: text, label: clip?.label ?? "") { [weak self] text, label in
            guard let self else { return false }
            do {
                let payload = try RichTextContent.payload(text)
                let capture = CapturedClip(payload: payload, kind: ContentRules.kind(text: text.string, hasImage: false, hasFiles: false),
                                           text: text.string, sourceName: clip?.sourceName ?? AppBrand.name,
                                           sourceBundleID: clip?.sourceBundleID ?? Bundle.main.bundleIdentifier ?? "dev.clipdeck.local")
                if let clip { return self.store.replace(clip, with: capture, label: label) }
                guard let id = self.store.insert(capture, userInitiated: true, label: label) else { return false }
                self.switchFilter(.history); self.selection.reset(to: id)
                return true
            } catch { self.store.errorMessage = error.localizedDescription; return false }
        }
        hideShelf(restoreFocus: false)
        hidePreview()
        let window = CardEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 480),
                                      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.session = session; window.delegate = window
        window.title = session.title; window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: CardEditorView(session: session))
        window.onClose = { [weak self] in self?.showShelf(resetSelection: false) }
        session.close = { [weak window] in window?.close() }
        editorWindow = window
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let textView = session.textView { window.makeFirstResponder(textView) }
    }

    func performHistory(redoing: Bool = false) {
        if let text = NSApp?.keyWindow?.firstResponder as? NSTextView {
            if redoing { text.undoManager?.redo() } else { text.undoManager?.undo() }
            return
        }
        let succeeded = redoing ? store.redo() : store.undo()
        if succeeded {
            if !tabs.contains(filter) { switchFilter(.history) }
            selection.reconcile(with: visibleClips.map(\.id))
            scheduleRecognition()
        }
    }

    func rotateImage(_ clip: Clip, clockwise: Bool) {
        guard requirePaidFeature() else { return }
        guard let payload = store.payload(for: clip), let data = ImageTools.imageData(in: payload),
              let image = ImageTools.rotated(data, clockwise: clockwise), let thumbnail = ClipboardCapture.thumbnail(image) else {
            flash(L10n.tr("无法旋转这张图片")); return
        }
        let updated = CapturedClip(payload: PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: image)]]),
                                   kind: .image, text: "", thumbnail: thumbnail.data, sourceName: clip.sourceName,
                                   sourceBundleID: clip.sourceBundleID, imageWidth: thumbnail.width, imageHeight: thumbnail.height)
        if store.replace(clip, with: updated) { scheduleRecognition() }
    }

    func scheduleRecognition() {
        guard commerce.allowsPaidFeatures, recognitionTask == nil, store.ready,
              store.clips.contains(where: { $0.kind == .image && $0.recognitionState.isEmpty }) else { return }
        recognitionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let pending = self.store.clips.filter { $0.kind == .image && $0.recognitionState.isEmpty }
            for clip in pending {
                if Task.isCancelled || !self.commerce.allowsPaidFeatures { break }
                guard let payload = self.store.payload(for: clip), let data = ImageTools.imageData(in: payload) else {
                    self.store.setRecognizedText(clip.id, fingerprint: clip.fingerprint, result: nil)
                    continue
                }
                let result = await Task.detached(priority: .utility) { try? ImageTools.recognize(data) }.value
                self.store.setRecognizedText(clip.id, fingerprint: clip.fingerprint, result: result)
            }
            self.recognitionTask = nil
            self.scheduleRecognition()
        }
    }

    func copyImageText(_ clip: Clip, to pasteboard: NSPasteboard = .general) {
        guard !clip.recognizedText.isEmpty else { flash(L10n.tr("这张图片没有识别到文字")); return }
        pasteboard.clearContents()
        guard pasteboard.setString(clip.recognizedText, forType: .string) else { flash(L10n.tr("无法写入剪贴板")); return }
        acknowledgeOwnClipboardChange(on: pasteboard)
        recordCopiedClips([clip])
        flash(L10n.tr("已复制图片文字"))
    }

    func acceptCardDrop(_ providers: [NSItemProvider], before clip: Clip) -> Bool {
        guard requirePaidFeature() else { return false }
        guard case .board(let boardID) = filter, !isSearching,
              let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(ClipboardCapture.clipDragType) }) else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: ClipboardCapture.clipDragType) { [weak self] data, _ in
            guard let data, let ids = try? JSONDecoder().decode([String].self, from: data) else { return }
            Task { @MainActor in self?.store.moveClips(ids, before: clip.id, in: boardID) }
        }
        return true
    }
}
