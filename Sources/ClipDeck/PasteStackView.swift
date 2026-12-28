import AppKit
import SwiftUI

struct PasteStackView: View {
    @Bindable var controller: AppController
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "square.stack.3d.up")
                Text("粘贴栈").font(.headline)
                Spacer()
                Button { controller.pasteStack.reversed.toggle() } label: { Image(systemName: "arrow.up.arrow.down") }
                    .help("反转取出顺序")
                Button { controller.pasteStack.clear() } label: { Image(systemName: "trash") }.help("清空粘贴栈")
            }.buttonStyle(.plain).padding(16)
            Divider()
            if controller.pasteStack.entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "doc.on.clipboard").font(.system(size: 30, weight: .light))
                    Text("依次复制，依次粘贴").font(.headline)
                    Text("接下来复制的内容会按顺序放到这里。")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(controller.pasteStack.orderedEntries) { entry in
                    HStack(spacing: 10) {
                        if let data = entry.clip.thumbnail, let image = NSImage(data: data) {
                            Image(nsImage: image).resizable().scaledToFill().frame(width: 36, height: 36).clipped().cornerRadius(6)
                        } else { Image(systemName: entry.clip.kind.symbol).frame(width: 36, height: 36).foregroundStyle(.secondary) }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.clip.label.isEmpty ? (entry.clip.text.isEmpty ? entry.clip.kind.title : entry.clip.text) : entry.clip.label)
                                .lineLimit(2).font(.system(size: 12))
                            Text(entry.clip.sourceName).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                    .contextMenu { Button("删除", role: .destructive) { controller.pasteStack.remove(entry.id) } }
                    .swipeActions { Button("删除", role: .destructive) { controller.pasteStack.remove(entry.id) } }
                }.listStyle(.plain)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L10n.fmt("%lld 项", controller.pasteStack.entries.count)).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("复制下一项") { controller.consumeStack() }.disabled(controller.pasteStack.entries.isEmpty)
                }
                Text("复制下一项，再到目标 App 按 ⌘V。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(14)
        }
        .frame(width: 320, height: 460)
        .background(.regularMaterial)
    }
}

final class PasteStackPanel: NSPanel {
    var onClose: (() -> Void)?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func close() { super.close(); onClose?() }
}
