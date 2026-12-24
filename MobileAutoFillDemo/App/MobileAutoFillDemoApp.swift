import AuthenticationServices
import SwiftUI
import UIKit

@main
struct MobileAutoFillDemoApp: App {
    var body: some Scene { WindowGroup { MobileHomeView() } }
}

private struct MobileEditRequest: Identifiable {
    let id = UUID()
    let card: DemoSnippet?
}

private enum MobileTab: Hashable {
    case records, typing, settings
}

private struct MobileHomeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var library = MobileLibraryModel()
    @State private var query = ""
    @State private var editor: MobileEditRequest?
    @State private var clearConfirmation = false
    @State private var cloudClearConfirmation = false
    @State private var selectedTab: MobileTab = .records
    // Trial text survives tab changes for this app session, without being
    // written to the library, preferences, files, or CloudKit.
    @State private var typingSingleLine = ""
    @State private var typingMultiLine = ""

    private var filtered: [DemoSnippet] { library.cards.filter { $0.matches(query) } }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                List {
                    Section {
                        Label("\(library.cards.count) 条复制记录", systemImage: "doc.on.clipboard")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text("在小贴键盘点“记录”，即可选一条直接输入。")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            PasteButton(payloadType: String.self) { values in
                                guard !values.isEmpty else { return }
                                _ = library.saveCard(existing: nil, title: "", text: values.joined(separator: "\n"))
                            }
                            .controlSize(.small)
                            .accessibilityIdentifier("mobile.library.saveClipboardText")
                            Text("将手机复制的文字保存到小贴")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !MobileLibraryStore.sharedContainerAvailable {
                            Text("当前使用 App 本地资料库；共享权限配置完成后，键盘才能读取这些记录。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if MobileCloudReader.configuration != nil {
                            Button { selectedTab = .settings } label: {
                                Label(library.snapshot.cloudEnabled ? "查看 iCloud 下载状态" : "连接 Mac 的复制记录",
                                      systemImage: "icloud.and.arrow.down")
                            }
                            .accessibilityIdentifier("mobile.library.cloudSettings")
                        }
                    }
                    Section("复制记录") {
                        if filtered.isEmpty {
                            ContentUnavailableView(query.isEmpty ? "还没有文字" : "没有匹配记录",
                                                   systemImage: "text.page", description: Text("点右上角加号，保存一条常用文字。"))
                        }
                        ForEach(filtered) { card in
                            Button { editor = MobileEditRequest(card: card) } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text(card.title).font(.headline).foregroundStyle(.primary)
                                        Spacer(minLength: 8)
                                        Text(originTitle(card.origin)).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Text(card.text).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                                }.padding(.vertical, 5)
                            }
                            .accessibilityIdentifier("mobile.library.\(card.id)")
                            .swipeActions {
                                Button(role: .destructive) { library.delete(card) } label: { Label("移除", systemImage: "trash") }
                            }
                        }
                    }
                    Section {
                        Text("修改后，小贴键盘切回卡片页或点刷新即可读取；快捷指令每次运行都会重新读取。最多保存最近 200 条文字。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .searchable(text: $query, prompt: "搜索文字卡片")
                .navigationTitle("小贴")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { editor = MobileEditRequest(card: nil) } label: { Label("新增文字", systemImage: "plus") }
                            .accessibilityIdentifier("mobile.library.add")
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button { library.reload() } label: { Label("刷新记录", systemImage: "arrow.clockwise") }
                    }
                }
            }
            .tabItem { Label("记录", systemImage: "rectangle.stack") }
            .tag(MobileTab.records)

            MobileTypingView(cards: library.cards,
                             singleLine: $typingSingleLine,
                             multiLine: $typingMultiLine,
                             onReturnHome: { selectedTab = .records })
                .tabItem { Label("试打", systemImage: "keyboard") }
                .tag(MobileTab.typing)

            NavigationStack {
                Form {
                    Section("小贴键盘") {
                        Text("设置 → 通用 → 键盘 → 键盘 → 添加新键盘，选择小贴。输入时长按地球键切换。")
                        Text("中英文打字可离线使用。复制记录的可用状态请查看键盘“记录”页；iCloud 下载由主 App 执行。键盘不上传按键或宿主文字。")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("打开本 App 的系统设置", systemImage: "gearshape") { openAppSettings() }
                    }
                    Section("iCloud 文字下载") {
                        if let config = MobileCloudReader.configuration {
                            LabeledContent("当前环境", value: config.environment)
                            Toggle("从 Mac 下载文字记录", isOn: Binding(get: { library.snapshot.cloudEnabled },
                                                                 set: { library.setCloudEnabled($0) }))
                            Button(library.isRefreshing ? "正在下载…" : "立即刷新", systemImage: "arrow.clockwise.icloud") {
                                Task { await library.refreshCloud() }
                            }
                            .disabled(!library.snapshot.cloudEnabled || library.isRefreshing)
                        } else {
                            Text("此安装包尚未配置 iCloud 权限，当前使用手机本地记录。")
                                .foregroundStyle(.secondary)
                        }
                        if let date = library.snapshot.cloudLastSuccess {
                            LabeledContent("上次下载") { Text(date, style: .relative).font(.caption) }
                        }
                        if let message = library.cloudMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
                        Text("演示版仅下载私人 iCloud 中的文字，不上传手机记录，也不修改 Mac 或云端资料。进入主 App 时会尝试刷新；后台即时同步尚未实现。键盘和快捷指令读取手机缓存。")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("移除下载卡片只影响手机副本；云端记录之后发生更新或重新完整下载时，可能再次出现。编辑下载卡片会另存为手机本地文字。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("快捷指令") {
                        Text("在快捷指令中使用“获取最近小贴”，接“从列表中选择”和“复制到剪贴板”，即可读取动态列表。现有固定五条的背面复制快捷指令不会自动改为这一新版。")
                            .font(.callout)
                    }
                    Section("本机资料") {
                        Button("补回五张演示卡片") { library.restoreDemoCards() }
                        Button("清除 iCloud 下载副本并暂停", role: .destructive) { cloudClearConfirmation = true }
                        Button("清空手机全部记录并暂停下载", role: .destructive) { clearConfirmation = true }
                    }
                    Section("数据说明") {
                        Text("手机记录保存在 App 共享容器中。没有自动监听系统剪贴板，也不保存试打框内容。键盘、快捷指令和自动填充是三个独立入口；密码输入框等系统限制场景会使用系统键盘。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("设置")
            }
            .tabItem { Label("设置", systemImage: "gearshape") }
            .tag(MobileTab.settings)
        }
        .tint(DemoPalette.accent)
        .sheet(item: $editor) { request in
            MobileCardEditor(card: request.card) { title, text in
                library.saveCard(existing: request.card, title: title, text: text)
            }
        }
        .alert("暂未完成", isPresented: Binding(get: { library.errorMessage != nil },
                                           set: { if !$0 { library.errorMessage = nil } })) {
            Button("好", role: .cancel) { library.errorMessage = nil }
        } message: { Text(library.errorMessage ?? "") }
        .confirmationDialog("清空手机全部文字并暂停下载？Mac 和 iCloud 原记录会保留。", isPresented: $clearConfirmation, titleVisibility: .visible) {
            Button("清空手机记录", role: .destructive) { library.clearAllLocalRecords() }
        }
        .confirmationDialog("清除手机上的 iCloud 下载副本并暂停下载？手机自建文字会保留。", isPresented: $cloudClearConfirmation, titleVisibility: .visible) {
            Button("清除下载副本", role: .destructive) { library.clearCloudCopies() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                library.reload()
                Task {
                    try? await KeyboardRelayClient.shared.cleanupAbandonedRequest()
                    await library.refreshCloud()
                }
            }
        }
        .task {
            try? await KeyboardRelayClient.shared.cleanupAbandonedRequest()
            await library.refreshCloud()
        }
    }

    private func originTitle(_ origin: DemoSnippet.Origin) -> String {
        switch origin { case .demo: "演示"; case .local: "手机"; case .cloud: "iCloud" }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

private struct MobileCardEditor: View {
    @Environment(\.dismiss) private var dismiss
    let card: DemoSnippet?
    let onSave: (String, String) -> Bool
    @State private var title: String
    @State private var text: String

    init(card: DemoSnippet?, onSave: @escaping (String, String) -> Bool) {
        self.card = card; self.onSave = onSave
        _title = State(initialValue: card?.title ?? "")
        _text = State(initialValue: card?.text ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("标题") { TextField("留空时使用第一行", text: $title) }
                Section("文字") {
                    TextEditor(text: $text).frame(minHeight: 220)
                        .accessibilityIdentifier("mobile.library.editor.text")
                }
                if card?.origin == .cloud {
                    Section { Text("保存会新建手机本地卡片，Mac 与 iCloud 原记录保持不变。")
                            .font(.caption).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle(card == nil ? "新增文字" : card?.origin == .cloud ? "编辑手机副本" : "编辑文字")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { if onSave(title, text) { dismiss() } }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count > MobileLibraryStore.maximumTextLength)
                }
            }
        }
    }
}

private struct MobileTypingView: View {
    private enum Field: Hashable { case singleLine, multiLine }

    let cards: [DemoSnippet]
    @Binding var singleLine: String
    @Binding var multiLine: String
    let onReturnHome: () -> Void
    @FocusState private var focusedField: Field?
    @State private var providerEnabled = false
    @State private var requesting = false
    @State private var lastRequest: Date?
    @State private var status: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("试试小贴中英文键盘") {
                    Text("长按地球键切换到小贴。输入 nihao，选择“你好”；切到英文试打 Hello Xiaotie，再打开卡片页点一条文字。")
                        .font(.callout)
                    TextField("单行输入框", text: $singleLine)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($focusedField, equals: .singleLine)
                        .accessibilityIdentifier("demo.host.singleLine")
                    TextEditor(text: $multiLine).frame(height: 160)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($focusedField, equals: .multiLine)
                        .accessibilityIdentifier("demo.host.multiLine")
                    Text("左上角可随时返回主页；右上角可收起键盘。试打内容只保留在这次 App 会话内，不会加入复制记录。")
                        .font(.caption).foregroundStyle(.secondary)
                    let matches = cards.filter { singleLine.contains($0.text) || multiLine.contains($0.text) }.map(\.id)
                    if !matches.isEmpty {
                        Label("已填入卡片文字", systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(DemoPalette.accent)
                    }
                }
                Section("原有文字自动填充") {
                    LabeledContent("状态", value: providerEnabled ? "已启用" : "尚未确认启用")
                    Button(requesting ? "等待系统确认…" : "启用文字自动填充") { requestAutoFill() }.disabled(requesting)
                    Button("打开自动填充设置") {
                        ASSettingsHelper.openCredentialProviderAppSettings { _ in }
                    }
                    Text("保留原输入法时，可长按输入框，走“自动填充 → 密码 → 小贴”。启用项在系统密码提供者列表中，本 App 只提供普通文字。")
                        .font(.caption).foregroundStyle(.secondary)
                    if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("试打")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismissKeyboard()
                        onReturnHome()
                    } label: { Label("返回主页", systemImage: "chevron.backward") }
                    .labelStyle(.titleAndIcon)
                    .accessibilityIdentifier("mobile.typing.returnHome")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { dismissKeyboard() } label: {
                        Label("收起键盘", systemImage: "keyboard.chevron.compact.down")
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityLabel("收起键盘")
                    .accessibilityIdentifier("mobile.typing.dismissKeyboard")

                    Button("清空") { singleLine = ""; multiLine = "" }
                        .accessibilityLabel("清空试打")
                        .accessibilityIdentifier("mobile.typing.clear")
                }
            }
            .task { refreshAutoFillStatus() }
        }
    }

    private func dismissKeyboard() {
        focusedField = nil
        // This only resigns a first responder inside the containing app. It
        // does not open or control another app or change any text contents.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func refreshAutoFillStatus() {
        ASCredentialIdentityStore.shared.getState { state in
            let enabled = state.isEnabled
            Task { @MainActor in providerEnabled = enabled }
        }
    }

    private func requestAutoFill() {
        guard !requesting else { return }
        if let lastRequest, Date().timeIntervalSince(lastRequest) < 10 { status = "请稍等 10 秒再重试。"; return }
        lastRequest = Date(); requesting = true
        ASSettingsHelper.requestToTurnOnCredentialProviderExtension { enabled in
            Task { @MainActor in
                requesting = false; providerEnabled = enabled
                status = enabled ? "已启用，可以从上方输入框长按验证。" : "尚未启用，可在自动填充设置中选择小贴。"
            }
        }
    }
}
