import AppKit

/// Imports clipboard text and local CSS without creating a web view or fetching resources.
enum LocalHTMLText {
    static func render(_ data: Data) -> NSAttributedString? {
        // The sanitizer returns UTF-8 and removes the source encoding declaration.
        let html = String(decoding: data, as: UTF8.self)
        guard let document = try? XMLDocument(xmlString: html, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]) else { return nil }
        let rules = styleRules((try? document.nodes(forXPath: "//style")) ?? [])
        let output = NSMutableAttributedString(string: "")
        let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
        func newline(_ attributes: [NSAttributedString.Key: Any]) {
            if output.length > 0 && !output.string.hasSuffix("\n") { output.append(NSAttributedString(string: "\n", attributes: attributes)) }
        }
        func visit(_ node: XMLNode, attributes inherited: [NSAttributedString.Key: Any], preservingWhitespace: Bool) {
            if node.kind == .text {
                var text = node.stringValue ?? ""
                if !preservingWhitespace {
                    text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    if output.length == 0 || output.string.hasSuffix("\n") { text = text.trimmingCharacters(in: .whitespaces) }
                }
                output.append(NSAttributedString(string: text, attributes: inherited)); return
            }
            guard let element = node as? XMLElement else {
                for child in node.children ?? [] { visit(child, attributes: inherited, preservingWhitespace: preservingWhitespace) }
                return
            }
            let tag = element.name?.lowercased() ?? ""
            if ["head", "script", "style", "iframe", "object", "svg", "link", "img", "video", "audio", "embed"].contains(tag) { return }
            var attributes = inherited
            var styles: [String: String] = [:]
            let classes = Set((element.attribute(forName: "class")?.stringValue ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
            let id = element.attribute(forName: "id")?.stringValue ?? ""
            for (selector, values) in rules where selector == tag || selector == "#" + id ||
                classes.contains(where: { selector == "." + $0 || selector == tag + "." + $0 }) {
                styles.merge(values) { _, right in right }
            }
            styles.merge(declarations(element.attribute(forName: "style")?.stringValue ?? "")) { _, right in right }
            if ["b", "strong"].contains(tag) { styles["font-weight"] = "bold" }
            if ["i", "em"].contains(tag) { styles["font-style"] = "italic" }
            if tag == "u" { styles["text-decoration"] = "underline" }
            if ["s", "strike", "del"].contains(tag) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let color = element.attribute(forName: "color")?.stringValue { styles["color"] = color }
            apply(styles, to: &attributes)
            if ["code", "pre"].contains(tag) {
                let font = attributes[.font] as? NSFont ?? NSFont.systemFont(ofSize: 13)
                attributes[.font] = NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
            }
            if tag == "a", let value = element.attribute(forName: "href")?.stringValue,
               let url = URL(string: value), ["https", "http", "mailto", "file"].contains(url.scheme?.lowercased() ?? "") {
                attributes[.link] = url
            }
            if tag == "br" { output.append(NSAttributedString(string: "\n", attributes: attributes)); return }
            let block = ["p", "div", "section", "article", "pre", "blockquote", "li", "h1", "h2", "h3", "h4", "tr"].contains(tag)
            if block { newline(attributes) }
            if tag == "li" { output.append(NSAttributedString(string: "• ", attributes: attributes)) }
            for child in element.children ?? [] { visit(child, attributes: attributes, preservingWhitespace: preservingWhitespace || tag == "pre") }
            if block { newline(attributes) }
            if ["td", "th"].contains(tag) { output.append(NSAttributedString(string: "\t", attributes: attributes)) }
        }
        let body = (try? document.nodes(forXPath: "//body"))?.first ?? document.rootElement()
        guard let body else { return nil }
        visit(body, attributes: base, preservingWhitespace: false)
        return output
    }

    private static func styleRules(_ nodes: [XMLNode]) -> [(String, [String: String])] {
        guard let regex = try? NSRegularExpression(pattern: "(?s)([^{}]+)\\{([^{}]*)\\}") else { return [] }
        return nodes.flatMap { node in
            let text = node.stringValue ?? "", source = text as NSString
            return regex.matches(in: text, range: NSRange(location: 0, length: source.length)).flatMap { match -> [(String, [String: String])] in
                let values = declarations(source.substring(with: match.range(at: 2)))
                return source.substring(with: match.range(at: 1)).split(separator: ",").map {
                    (String($0).trimmingCharacters(in: .whitespacesAndNewlines), values)
                }
            }
        }
    }

    private static func declarations(_ string: String) -> [String: String] {
        var values: [String: String] = [:]
        for part in string.split(separator: ";") {
            let pair = part.split(separator: ":", maxSplits: 1)
            if pair.count == 2 { values[pair[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = pair[1].trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return values
    }

    private static func apply(_ styles: [String: String], to attributes: inout [NSAttributedString.Key: Any]) {
        let manager = NSFontManager.shared
        var font = attributes[.font] as? NSFont ?? NSFont.systemFont(ofSize: 13)
        if let family = styles["font-family"]?.split(separator: ",").first {
            font = manager.convert(font, toFamily: family.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "'\""))))
        }
        if let size = styles["font-size"], let number = Double(size.prefix { $0.isNumber || $0 == "." }), number > 0 {
            font = manager.convert(font, toSize: min(512, number * (size.lowercased().contains("px") ? 0.75 : 1)))
        }
        if let weight = styles["font-weight"]?.lowercased() {
            font = weight == "bold" || weight == "bolder" || (Int(weight) ?? 0) >= 600
                ? manager.convert(font, toHaveTrait: .boldFontMask) : manager.convert(font, toNotHaveTrait: .boldFontMask)
        }
        if let style = styles["font-style"]?.lowercased() {
            font = style == "italic" || style == "oblique" ? manager.convert(font, toHaveTrait: .italicFontMask) : manager.convert(font, toNotHaveTrait: .italicFontMask)
        }
        attributes[.font] = font
        if styles["text-decoration"]?.contains("underline") == true { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if let color = styles["color"].flatMap(color) { attributes[.foregroundColor] = color }
        if let color = styles["background-color"].flatMap(color) { attributes[.backgroundColor] = color }
        if let alignment = styles["text-align"] {
            let paragraph = (attributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            paragraph.alignment = ["center": .center, "right": .right, "justify": .justified][alignment] ?? .left
            attributes[.paragraphStyle] = paragraph
        }
    }

    private static func color(_ string: String) -> NSColor? {
        let value = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let names: [String: NSColor] = ["red": .red, "blue": .blue, "green": .systemGreen, "black": .black, "white": .white,
                                       "yellow": .yellow, "gray": .gray, "grey": .gray, "orange": .orange, "purple": .purple]
        if let color = names[value] { return color }
        if value.hasPrefix("#") {
            var hex = String(value.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            if hex.count == 6, let rgb = UInt64(hex, radix: 16) {
                return NSColor(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                               blue: Double(rgb & 255) / 255, alpha: 1)
            }
        }
        if value.hasPrefix("rgb"), let start = value.firstIndex(of: "("), let end = value.firstIndex(of: ")") {
            let components = value[value.index(after: start)..<end].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if components.count >= 3 { return NSColor(red: components[0] / 255, green: components[1] / 255,
                                                     blue: components[2] / 255, alpha: components.count > 3 ? components[3] : 1) }
        }
        return nil
    }
}
