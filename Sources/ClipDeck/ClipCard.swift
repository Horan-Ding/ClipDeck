import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ClipCard: View {
    let clip: Clip
    let index: Int
    let selected: Bool
    let select: () -> Void
    let copyAndClose: () -> Void
    let rename: () -> Void
    var searchQuery = ""
    var quickSymbol = "⌘"
    var showQuickShortcut = false
    var loadListPreview: @MainActor () -> String? = { nil }
    @State private var listPreview: String?
    @State private var hovering = false
    @State private var image: NSImage?
    @State private var appIcon: NSImage?
    @State private var fileIcon: NSImage?
    private var tint: Color { ShelfPalette.color(for: clip) }
    private var isCode: Bool {
        clip.kind == .text && ["Xcode", "VSCode", "Terminal", "iterm"].contains { clip.sourceBundleID.localizedCaseInsensitiveContains($0) }
    }
    private var swatchTextColor: Color {
        let color = NSColor(Color(hex: clip.text) ?? tint).usingColorSpace(.sRGB)
        guard let color else { return .white }
        return color.redComponent * 0.2126 + color.greenComponent * 0.7152 + color.blueComponent * 0.0722 > 0.6
            ? .black.opacity(0.75) : .white
    }

    var body: some View {
        GeometryReader { bounds in
            VStack(spacing: 0) {
                header.frame(height: 36)
                content.frame(width: bounds.size.width, height: max(0, bounds.size.height - 76)).clipped()
                footer.frame(height: 40)
            }
            .frame(width: bounds.size.width, height: bounds.size.height)
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? ShelfPalette.accent : Color.primary.opacity(0.07), lineWidth: selected ? 2 : 0.7))
        .shadow(color: selected ? ShelfPalette.accent.opacity(0.12) : .black.opacity(hovering ? 0.08 : 0.035), radius: hovering ? 8 : 4, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onHover { hovering = $0 }
        .onTapGesture(count: 2, perform: copyAndClose)
        .onTapGesture(perform: select)
        .task(id: clip.fingerprint) {
            listPreview = clip.kind == .text && !isCode ? loadListPreview() : nil
            image = clip.thumbnail.flatMap(NSImage.init(data:))
            if clip.kind == .file, let url = URL(string: clip.text), url.isFileURL {
                fileIcon = NSWorkspace.shared.icon(forFile: url.path)
            }
        }
        .task(id: clip.sourceBundleID) {
            appIcon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: clip.sourceBundleID)
                .map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(clip.label.isEmpty ? clip.kind.title : clip.label)，\(clip.sourceName)，\(clip.text.isEmpty ? clip.footnote : String(clip.text.prefix(120)))")
        .accessibilityValue(selected ? "已选中" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { select() }
        .accessibilityAction(named: "复制并收起", copyAndClose)
        .accessibilityAction(named: "重命名", rename)
        .accessibilityIdentifier("clip-\(clip.id)")
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: clip.kind.symbol).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint).frame(width: 22, height: 22)
                .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
            Text(clip.label.isEmpty ? clip.kind.title : clip.label)
                .font(.system(size: 11, weight: .semibold)).lineLimit(1)
                .onTapGesture(perform: rename).help("重命名 · ⌘R")
            Spacer(minLength: 4)
            TimelineView(.periodic(from: .now, by: 60)) { _ in
                Text(clip.lastCopiedAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))
                    .font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1)
            }
        }.padding(.horizontal, 12)
    }

    private var footer: some View {
        HStack(spacing: 5) {
            if let appIcon { Image(nsImage: appIcon).resizable().frame(width: 14, height: 14) }
            Text(clip.sourceName).font(.system(size: 10)).lineLimit(1)
            Spacer(minLength: 4)
            if clip.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(ShelfPalette.accent) }
            if showQuickShortcut && index < 9 {
                Text("\(quickSymbol)\(index + 1)").font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(ShelfPalette.accent)
            } else {
                Text(clip.kind == .link ? (URL(string: clip.text)?.host ?? "链接") : clip.footnote)
                    .font(.system(size: 10)).lineLimit(1).foregroundStyle(.tertiary)
            }
        }
        .foregroundStyle(.secondary).padding(.horizontal, 12)
        .overlay(alignment: .top) { Rectangle().fill(.primary.opacity(0.045)).frame(height: 0.5).padding(.horizontal, 12) }
    }

    @ViewBuilder private var content: some View {
        switch clip.kind {
        case .image:
            GeometryReader { geometry in
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: max(0, geometry.size.width - 20), height: max(0, geometry.size.height - 4))
                        .overlay { ImageTextOverlay(clip: clip, query: searchQuery,
                                                   size: CGSize(width: max(0, geometry.size.width - 20), height: max(0, geometry.size.height - 4)), fill: true) }
                        .clipShape(RoundedRectangle(cornerRadius: 9)).padding(.horizontal, 10).padding(.vertical, 2)
                } else {
                    Image(systemName: "photo").font(.system(size: 30, weight: .light))
                        .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(.tertiary)
                }
            }
        case .color:
            ZStack {
                RoundedRectangle(cornerRadius: 9).fill(Color(hex: clip.text) ?? tint)
                Text(clip.text.uppercased()).font(.system(size: 24, weight: .medium, design: .monospaced)).foregroundStyle(swatchTextColor)
            }.padding(.horizontal, 10).padding(.vertical, 2)
        case .link:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "link").font(.system(size: 19, weight: .medium)).foregroundStyle(tint)
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 12)).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                Text(URL(string: clip.text)?.host ?? clip.text).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                Text(clip.text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .file:
            VStack(spacing: 8) {
                if let fileIcon { Image(nsImage: fileIcon).resizable().scaledToFit().frame(width: 64, height: 64) }
                else { Image(systemName: "doc").font(.system(size: 40, weight: .light)).foregroundStyle(tint) }
                Text(URL(string: clip.text)?.lastPathComponent ?? clip.text).font(.system(size: 12, weight: .medium)).lineLimit(2)
            }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .text:
            Text(highlightedText).font(.system(size: isCode ? 11 : 13, design: isCode ? .monospaced : .default))
                .foregroundStyle(isCode ? Color(red: 0.82, green: 0.87, blue: 0.9) : .primary)
                .lineSpacing(3).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(12)
                .background(isCode ? Color(red: 0.13, green: 0.18, blue: 0.20) : tint.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                .padding(.horizontal, 10).padding(.vertical, 2).clipped()
        }
    }

    private var highlightedText: AttributedString {
        var text = AttributedString(listPreview ?? clip.text)
        if !searchQuery.isEmpty, let range = text.range(of: searchQuery, options: [.caseInsensitive, .diacriticInsensitive]) {
            text[range].backgroundColor = .yellow.opacity(0.45)
        }
        return text
    }
}

struct ImageTextOverlay: View {
    let clip: Clip
    let query: String
    let size: CGSize
    let fill: Bool
    var body: some View {
        let width = CGFloat(max(1, clip.imageWidth)), height = CGFloat(max(1, clip.imageHeight))
        let scale = fill ? max(size.width / width, size.height / height) : min(size.width / width, size.height / height)
        let rendered = CGSize(width: width * scale, height: height * scale)
        let regions = query.isEmpty ? [] : clip.textRegions.filter { $0.text.localizedStandardContains(query) }
        ZStack(alignment: .topLeading) {
            ForEach(Array(regions.enumerated()), id: \.offset) { _, region in
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.yellow.opacity(0.35)).overlay(RoundedRectangle(cornerRadius: 2).stroke(.yellow, lineWidth: 1))
                    .frame(width: region.width * rendered.width, height: region.height * rendered.height)
                    .offset(x: (size.width - rendered.width) / 2 + region.x * rendered.width,
                            y: (size.height - rendered.height) / 2 + (1 - region.y - region.height) * rendered.height)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped().allowsHitTesting(false)
    }
}

struct PreviewView: View {
    let clip: Clip
    let store: ClipStore
    @State private var image: NSImage?
    var body: some View {
        Group {
            if clip.kind == .image {
                if let image { Image(nsImage: image).resizable().scaledToFit().padding(20) }
                else { ProgressView() }
            } else {
                ScrollView {
                    Text(clip.text).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            if clip.kind == .image, let payload = store.payload(for: clip) {
                let all = payload.items.flatMap { $0 }
                let data = all.first { $0.type == NSPasteboard.PasteboardType.png.rawValue }?.data
                    ?? all.first { $0.type == NSPasteboard.PasteboardType.tiff.rawValue }?.data
                image = data.flatMap(NSImage.init(data:))
            }
        }
    }
}
