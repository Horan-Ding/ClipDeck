import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class PreviewSession {
    let items: [Clip]
    var index: Int
    @ObservationIgnored weak var controller: AppController?
    init(items: [Clip], selected: String, controller: AppController) {
        self.items = items; index = items.firstIndex { $0.id == selected } ?? 0; self.controller = controller
    }
    var current: Clip {
        let original = items[index]
        return controller?.store.clips.first { $0.id == original.id } ?? original
    }
    func move(_ direction: Int) { index = max(0, min(items.count - 1, index + direction)) }
}

struct PreviewGallery: View {
    @Bindable var session: PreviewSession
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if session.items.count > 1 {
                    Button { session.move(-1) } label: { Image(systemName: "chevron.left") }.disabled(session.index == 0)
                    Text("\(session.index + 1) / \(session.items.count)").font(.caption).monospacedDigit()
                    Button { session.move(1) } label: { Image(systemName: "chevron.right") }.disabled(session.index + 1 == session.items.count)
                }
                Text(session.current.label.isEmpty ? session.current.kind.title : session.current.label).font(.headline).lineLimit(1)
                Spacer()
                if session.current.kind == .image {
                    Button { session.controller?.rotateImage(session.current, clockwise: false) } label: { Image(systemName: "rotate.left") }
                        .help("向左旋转")
                    Button { session.controller?.rotateImage(session.current, clockwise: true) } label: { Image(systemName: "rotate.right") }
                        .help("向右旋转")
                    Button("复制文字") { session.controller?.copyImageText(session.current) }.disabled(session.current.recognizedText.isEmpty)
                } else if session.current.kind != .file {
                    Button("编辑…") { session.controller?.openEditor(session.current) }.keyboardShortcut("e", modifiers: .command)
                }
                Button("复制") { session.controller?.copy(session.current) }
            }.buttonStyle(.borderless).padding(14)
            Divider()
            if let controller = session.controller {
                PreviewContent(clip: session.current, controller: controller)
            }
            Divider()
            HStack {
                Text(session.current.sourceName)
                Spacer()
                Text(session.current.footnote)
            }.font(.caption).foregroundStyle(.secondary).padding(12)
        }
        .frame(minWidth: 520, minHeight: 340)
    }
}

struct PreviewContent: View {
    let clip: Clip
    let controller: AppController
    @State private var image: NSImage?
    @State private var attributed: NSAttributedString?
    var body: some View {
        Group {
            if clip.kind == .image {
                GeometryReader { geometry in
                    if let image {
                        Image(nsImage: image).resizable().scaledToFit().frame(width: geometry.size.width, height: geometry.size.height)
                            .overlay { ImageTextOverlay(clip: clip, query: controller.query, size: geometry.size, fill: false) }
                    } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                }.padding(18)
            } else if let attributed {
                ReadOnlyRichText(text: attributed)
            } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: clip.fingerprint) {
            guard let payload = controller.store.payload(for: clip) else { return }
            if clip.kind == .image { image = ImageTools.imageData(in: payload).flatMap(NSImage.init(data:)) }
            else {
                let text = NSMutableAttributedString(attributedString: RichTextContent.attributed(payload, fallback: clip.text))
                if !controller.query.isEmpty {
                    let range = (text.string as NSString).range(of: controller.query, options: [.caseInsensitive, .diacriticInsensitive])
                    if range.location != NSNotFound { text.addAttribute(.backgroundColor, value: NSColor.yellow.withAlphaComponent(0.5), range: range) }
                }
                attributed = text
            }
        }
    }
}

struct ReadOnlyRichText: NSViewRepresentable {
    let text: NSAttributedString
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true
        let view = NSTextView(); view.isEditable = false; view.isSelectable = true
        view.isVerticallyResizable = true; view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainerInset = NSSize(width: 20, height: 20)
        scroll.documentView = view
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, !view.attributedString().isEqual(to: text) else { return }
        view.textStorage?.setAttributedString(text)
    }
}
