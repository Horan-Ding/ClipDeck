import AppKit
import SwiftUI

struct ClipListRow: View {
    let clip: Clip
    let index: Int
    let selected: Bool
    let select: () -> Void
    let copyAndClose: () -> Void
    let rename: () -> Void
    var quickSymbol: String
    var showQuickShortcut: Bool
    var loadListPreview: @MainActor () -> String? = { nil }
    @State private var listPreview: String?
    @State private var thumbnail: NSImage?

    private var title: String {
        if !clip.label.isEmpty { return clip.label }
        if clip.kind == .image { return L10n.fmt("图片 · %lld × %lld", clip.imageWidth, clip.imageHeight) }
        if clip.kind == .file { return URL(string: clip.text)?.lastPathComponent ?? L10n.tr("文件") }
        return String((listPreview ?? clip.text).split(whereSeparator: \.isNewline).first ?? Substring(clip.kind.title))
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(ShelfPalette.color(for: clip).opacity(0.10))
                if clip.kind == .image, let thumbnail {
                    Image(nsImage: thumbnail).resizable().scaledToFill().frame(width: 46, height: 46).clipped()
                } else if clip.kind == .color {
                    (Color(hex: clip.text) ?? .purple)
                } else {
                    Image(systemName: clip.kind.symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(ShelfPalette.color(for: clip))
                }
            }.frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                HStack(spacing: 5) {
                    Text(clip.sourceName).lineLimit(1)
                    Text("·")
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        Text(clip.lastCopiedAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))).lineLimit(1)
                    }
                    if clip.pinned { Image(systemName: "pin.fill").foregroundStyle(ShelfPalette.accent) }
                }.font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if showQuickShortcut && index < 9 {
                Text("\(quickSymbol)\(index + 1)").font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(ShelfPalette.accent)
            } else if selected {
                Image(systemName: "return").font(.system(size: 12)).foregroundStyle(ShelfPalette.accent)
            }
        }
        .padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(selected ? ShelfPalette.accent.opacity(0.08) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? ShelfPalette.accent.opacity(0.6) : .primary.opacity(0.05), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture(count: 2, perform: copyAndClose).onTapGesture(perform: select)
        .task(id: clip.fingerprint) {
            listPreview = clip.kind == .text && clip.label.isEmpty ? loadListPreview() : nil
            thumbnail = clip.thumbnail.flatMap(NSImage.init(data:))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(clip.kind.title)，\(clip.sourceName)，\(title)")
        .accessibilityValue(selected ? "已选中" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { select() }
        .accessibilityAction(named: "复制并收起", copyAndClose)
        .accessibilityAction(named: "重命名", rename)
        .accessibilityIdentifier("clip-\(clip.id)")
    }
}
