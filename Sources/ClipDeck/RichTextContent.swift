import AppKit

enum RichTextContent {
    static func attributed(_ payload: PastePayload, fallback: String) -> NSAttributedString {
        let values = payload.items.flatMap(\.self)
        for (type, documentType) in [(NSPasteboard.PasteboardType.rtfd, NSAttributedString.DocumentType.rtfd),
                                     (.rtf, .rtf)] {
            if let data = values.first(where: { $0.type == type.rawValue })?.data,
               let text = try? NSAttributedString(data: data, options: [.documentType: documentType], documentAttributes: nil) {
                return text
            }
        }
        if let html = values.first(where: { $0.type == NSPasteboard.PasteboardType.html.rawValue })?.data,
           let text = LocalHTMLText.render(localHTML(html)) { return text }
        return NSAttributedString(string: fallback, attributes: [.font: NSFont.systemFont(ofSize: 13)])
    }

    /// A short preview for saved HTML bullet lists whose plain text omits the markers.
    static func listPreview(_ payload: PastePayload) -> String? {
        guard let html = payload.items.lazy.flatMap({ $0 }).first(where: {
            $0.type == NSPasteboard.PasteboardType.html.rawValue
        })?.data, html.count <= 256 * 1_024 else { return nil }
        let markup = String(decoding: html, as: UTF8.self)
        guard markup.range(of: #"<ul(?:\s|>)"#, options: [.regularExpression, .caseInsensitive]) != nil,
              markup.range(of: #"<ol(?:\s|>)"#, options: [.regularExpression, .caseInsensitive]) == nil,
              let list = LocalHTMLText.render(localHTML(html))?.string,
              list.contains("• ") else { return nil }
        return String(list.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_200))
    }

    /// The editor imports text formatting without resolving embedded web resources.
    static func localHTML(_ data: Data) -> Data {
        var html = String(decoding: data, as: UTF8.self)
        let patterns = [
            "(?is)<(script|iframe|object|svg|video|audio)\\b[^>]*>.*?</\\1\\s*>",
            "(?is)<(img|link|base|embed|source|meta|input|bgsound)\\b[^>]*>",
            "(?is)\\s(background|src|srcset)\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)",
            "(?is)url\\s*\\([^)]*\\)", "(?is)@import[^;]*;"
        ]
        for pattern in patterns { html = html.replacingOccurrences(of: pattern, with: "", options: .regularExpression) }
        return Data(html.utf8)
    }

    static func payload(_ text: NSAttributedString) throws -> PastePayload {
        let range = NSRange(location: 0, length: text.length)
        var values = [PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.string.utf8))]
        values.append(PasteRepresentation(type: NSPasteboard.PasteboardType.rtf.rawValue,
                                         data: try text.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])))
        if let html = try? text.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.html]) {
            values.append(PasteRepresentation(type: NSPasteboard.PasteboardType.html.rawValue, data: html))
        }
        if text.containsAttachments, let rtfd = try? text.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]) {
            values.append(PasteRepresentation(type: NSPasteboard.PasteboardType.rtfd.rawValue, data: rtfd))
        }
        let result = PastePayload(items: [values])
        guard result.byteCount <= ClipboardCapture.maxBytes else {
            throw NSError(domain: "ClipDeck", code: 2, userInfo: [NSLocalizedDescriptionKey: L10n.tr("内容超过 30 MB，未保存修改。")])
        }
        return result
    }

    static func joined(_ payloads: [PastePayload], texts: [String]) -> PastePayload? {
        let result = NSMutableAttributedString(string: "")
        for (index, payload) in payloads.enumerated() {
            if index > 0 { result.append(NSAttributedString(string: "\n")) }
            result.append(attributed(payload, fallback: texts[index]))
        }
        return try? self.payload(result)
    }
}
