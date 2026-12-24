import SwiftUI

enum DemoPalette {
    static let ink = Color(red: 0.10, green: 0.27, blue: 0.23)
    static let accent = Color(red: 0.13, green: 0.43, blue: 0.36)
    static let secondary = Color(red: 0.37, green: 0.46, blue: 0.41)
    static let cream = Color(red: 0.98, green: 0.98, blue: 0.95)
    static let mint = Color(red: 0.88, green: 0.94, blue: 0.89)

    static func fill(for tone: DemoSnippet.Tone) -> Color {
        switch tone {
        case .mint: Color(red: 0.88, green: 0.95, blue: 0.91)
        case .apricot: Color(red: 1.00, green: 0.94, blue: 0.85)
        case .lavender: Color(red: 0.93, green: 0.92, blue: 0.98)
        }
    }
}

struct DemoBackdrop: View {
    var body: some View {
        LinearGradient(colors: [DemoPalette.cream, DemoPalette.mint.opacity(0.65)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }
}

struct DemoBrandMark: View {
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: "square.stack.3d.up.fill")
            .font(.system(size: size * 0.47, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(DemoPalette.accent, in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

struct DemoSnippetCard: View {
    let snippet: DemoSnippet
    let actionLabel: String

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Image(systemName: snippet.symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(DemoPalette.accent)
                    .frame(width: 34, height: 34)
                    .background(DemoPalette.fill(for: snippet.tone), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(snippet.title).font(.headline).foregroundStyle(DemoPalette.ink)
                    Text(snippet.subtitle).font(.caption).foregroundStyle(DemoPalette.secondary)
                }
                Spacer(minLength: 8)
                Text(snippet.id)
                    .font(.caption2.monospaced().weight(.medium))
                    .foregroundStyle(DemoPalette.secondary)
            }

            Text(snippet.text)
                .font(.body)
                .foregroundStyle(DemoPalette.ink)
                .lineSpacing(4)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Text("演示文字")
                    .font(.caption2)
                    .foregroundStyle(DemoPalette.secondary)
                Spacer()
                Label(actionLabel, systemImage: "arrow.turn.down.left")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DemoPalette.accent)
            }
        }
        .padding(17)
        .background(.white.opacity(0.90), in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(DemoPalette.accent.opacity(0.09), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 22))
    }
}

struct DemoTextPicker: View {
    let onSelect: (DemoSnippet) -> Void
    let onCancel: () -> Void
    var notice: String? = nil
    @State private var query = ""
    @State private var snippets = MobileLibraryStore.load()

    private var filtered: [DemoSnippet] { snippets.filter { $0.matches(query) } }

    var body: some View {
        NavigationStack {
            ZStack {
                DemoBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        HStack(spacing: 12) {
                            DemoBrandMark(size: 42)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("选一条，填进去。")
                                    .font(.title2.bold()).foregroundStyle(DemoPalette.ink)
                                Text("选择后由系统填入原来的输入框")
                                    .font(.caption).foregroundStyle(DemoPalette.secondary)
                            }
                        }
                        .padding(.vertical, 8)

                        if let notice {
                            Label(notice, systemImage: "arrow.clockwise.circle")
                                .font(.callout).foregroundStyle(DemoPalette.secondary)
                        }

                        if filtered.isEmpty {
                            ContentUnavailableView.search(text: query)
                                .foregroundStyle(DemoPalette.secondary)
                        } else {
                            ForEach(filtered) { snippet in
                                Button { onSelect(snippet) } label: {
                                    DemoSnippetCard(snippet: snippet, actionLabel: "填入文字")
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("demo.insert.\(snippet.id)")
                            }
                        }

                        Text("这里显示手机上保存的小贴文字。图片、密码、通行密钥和验证码不在本次填入范围内。")
                            .font(.caption).foregroundStyle(DemoPalette.secondary)
                            .padding(.horizontal, 3)
                    }
                    .padding(18)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("小贴")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索小贴")
            .onAppear { snippets = MobileLibraryStore.load() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                        .tint(DemoPalette.accent)
                        .accessibilityIdentifier("demo.cancelInsertion")
                }
            }
        }
        .tint(DemoPalette.accent)
    }
}

struct DemoInstructions: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("用原来的输入法，取一条小贴。")
                .font(.title2.bold()).foregroundStyle(DemoPalette.ink)
            step("1", "开启扩展", "在演示 App 点“启用文字自动填充”并按系统提示操作；也可点“打开自动填充设置”，启用“小贴填充演示”。")
            step("2", "从输入框唤起", "先在演示 App 的输入框长按，打开“自动填充”，选择小贴的文字入口。")
            step("3", "选一张卡片", "在小贴选择页点一条文字，检查文字和换行是否回到原输入框。")
            step("4", "验证常用 App", "再到备忘录、Safari 或微信试一次。不同 App 的输入框可能提供不同的菜单。")
            Text("本演示仅验证普通文字填入，不提供或管理密码、通行密钥和验证码。启用入口可能与这些提供者位于同一设置页面。")
                .font(.callout).foregroundStyle(DemoPalette.secondary)
            Text("自动填充不读取系统剪贴板或保存原输入框内容。小贴记录由主 App 管理；主 App 中可选择从 iCloud 下载记录。")
                .font(.caption).foregroundStyle(DemoPalette.secondary)
        }
    }

    private func step(_ number: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number).font(.callout.bold()).foregroundStyle(DemoPalette.accent)
                .frame(width: 28, height: 28)
                .background(.white.opacity(0.9), in: Circle())
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline).foregroundStyle(DemoPalette.ink)
                Text(detail).font(.callout).foregroundStyle(DemoPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
