import Foundation

/// Text-only cards shared by the app, keyboard and Shortcuts action.
struct DemoSnippet: Identifiable, Hashable, Codable, Sendable {
    enum Tone: String, Codable, Sendable {
        case mint, apricot, lavender
    }

    enum Origin: String, Codable, Sendable { case demo, local, cloud }

    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let tone: Tone
    let text: String
    let origin: Origin
    let updatedAt: Date

    init(id: String, title: String, subtitle: String, symbol: String, tone: Tone, text: String,
         origin: Origin = .demo, updatedAt: Date = Date(timeIntervalSince1970: 0)) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tone = tone
        self.text = text
        self.origin = origin
        self.updatedAt = updatedAt
    }

    func matches(_ query: String) -> Bool {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return true }
        return [id, title, subtitle, text].contains {
            $0.range(of: value, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    static let all: [DemoSnippet] = [
        DemoSnippet(id: "XT-01", title: "一句问候", subtitle: "单行中文", symbol: "text.bubble", tone: .mint,
                    text: "你好，小贴自动填充测试成功。［XT-01］"),
        DemoSnippet(id: "XT-02", title: "一张待办", subtitle: "多行文字", symbol: "checklist", tone: .apricot,
                    text: "小贴演示待办［XT-02］\n① 选中这张文字卡片\n② 查看原输入框里的换行\n③ 保留灵感，继续创作"),
        DemoSnippet(id: "XT-03", title: "演示邮箱", subtitle: "example.com 测试地址", symbol: "envelope", tone: .lavender,
                    text: "demo.xt03@example.com"),
        DemoSnippet(id: "XT-04", title: "示例链接", subtitle: "只作为文字填入", symbol: "link", tone: .mint,
                    text: "https://example.com/xiaotie?demo=XT-04"),
        DemoSnippet(id: "XT-05", title: "留住一段灵感", subtitle: "较长段落与 Emoji", symbol: "sparkles", tone: .apricot,
                    text: "把零散的想法留在手边，等到需要时，再轻轻取出来。愿今天少一点来回查找，多一点专心创造。🌿［XT-05］")
    ]
}
