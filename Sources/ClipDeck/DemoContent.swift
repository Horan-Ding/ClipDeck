import AppKit

extension ClipStore {
    func seedDemo() {
        guard isDemo, clips.isEmpty else { return }
        let inspiration = addBoard(name: "灵感")
        _ = addBoard(name: "常用链接")
        _ = addBoard(name: "工作")
        let note = "留住每一次灵感\n\n有些想法稍纵即逝。\n有些画面值得珍藏。\n\n把喜欢的文字、图片和链接，\n放在随手就能找到的地方。"
        let entries: [(String, String, String)] = [
            (note, "备忘录", "com.apple.Notes"),
            ("https://developer.apple.com/design/", "Safari", "com.apple.Safari"),
            ("#F4A261", "设计", "com.apple.Preview"),
            ("Make room for the things\nthat matter.\n\nLess searching.\nMore creating.", "信息", "com.apple.MobileSMS"),
            ("let ideas = clipboard.history\n\nfor idea in ideas {\n    keep(idea)\n}", "Xcode", "com.apple.dt.Xcode")
        ]
        for (index, entry) in entries.enumerated() {
            let payload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(entry.0.utf8))]])
            let capture = CapturedClip(payload: payload, kind: ContentRules.kind(text: entry.0, hasImage: false, hasFiles: false),
                                       text: entry.0, sourceName: entry.1, sourceBundleID: entry.2)
            insert(capture, at: .now.addingTimeInterval(-Double(index + 2) * 360))
        }
        if let imageData = Self.landscape(), let thumb = ClipboardCapture.thumbnail(imageData) {
            let payload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: imageData)]])
            let capture = CapturedClip(payload: payload, kind: .image, text: "",
                                       thumbnail: thumb.data, sourceName: "预览", sourceBundleID: "com.apple.Preview",
                                       imageWidth: thumb.width, imageHeight: thumb.height)
            insert(capture, at: .now.addingTimeInterval(-90))
        }
        if let first = clips.first, let inspiration {
            togglePin(first)
            if let fresh = clips.first { toggleBoard(fresh, boardID: inspiration) }
        }
    }

    private static func landscape() -> Data? {
        let size = NSSize(width: 900, height: 1100)
        let image = NSImage(size: size)
        image.lockFocus()
        NSGradient(starting: NSColor(red: 0.97, green: 0.79, blue: 0.65, alpha: 1),
                   ending: NSColor(red: 0.99, green: 0.92, blue: 0.77, alpha: 1))?
            .draw(in: NSRect(origin: .zero, size: size), angle: 90)
        NSColor(red: 1, green: 0.96, blue: 0.79, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 530, y: 700, width: 200, height: 200)).fill()
        let layers: [(CGFloat, NSColor)] = [
            (650, NSColor(red: 0.47, green: 0.65, blue: 0.66, alpha: 1)),
            (490, NSColor(red: 0.22, green: 0.48, blue: 0.54, alpha: 1)),
            (320, NSColor(red: 0.10, green: 0.34, blue: 0.43, alpha: 1)),
            (130, NSColor(red: 0.06, green: 0.23, blue: 0.31, alpha: 1))
        ]
        for (index, layer) in layers.enumerated() {
            layer.1.setFill()
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 0, y: 0))
            path.line(to: NSPoint(x: 0, y: layer.0))
            path.curve(to: NSPoint(x: 900, y: layer.0 - 160),
                       controlPoint1: NSPoint(x: 240, y: layer.0 + CGFloat(index % 2 == 0 ? 240 : -130)),
                       controlPoint2: NSPoint(x: 610, y: layer.0 - CGFloat(index % 2 == 0 ? 360 : -210)))
            path.line(to: NSPoint(x: 900, y: 0))
            path.close()
            path.fill()
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        ("A QUIETER PLACE" as NSString).draw(in: NSRect(x: 0, y: 62, width: 900, height: 40), withAttributes: [
            .font: NSFont.systemFont(ofSize: 19, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.7), .kern: 8, .paragraphStyle: paragraph
        ])
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}
