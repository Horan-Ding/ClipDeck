import AppKit
import ServiceManagement
import SwiftUI

struct PreferencesView: View {
    @Bindable var controller: AppController
    @AppStorage("retentionDays") private var retentionDays = 0
    @AppStorage("excludedBundleIDs") private var excludedBundleIDs = "com.1password.1password\ncom.agilebits.onepassword7\ncom.apple.keychainaccess"
    @AppStorage("alwaysPlainText") private var alwaysPlainText = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        TabView {
            if controller.commerce.enabled {
                CommerceView(commerce: controller.commerce)
                    .tabItem {
                        #if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
                        Label("授权", systemImage: "checkmark.seal")
                        #else
                        Label("购买", systemImage: "checkmark.seal")
                        #endif
                    }
            }
            Form {
                Section("面板外观") {
                    Picker("显示方式", selection: Binding(get: { controller.shelfAppearance.displayMode }, set: { controller.setShelfDisplayMode($0) })) {
                        ForEach(ShelfDisplayMode.allCases) { mode in Text(mode.title).tag(mode) }
                    }
                    Picker("呼出位置", selection: Binding(get: { controller.shelfAppearance.position }, set: { controller.setShelfPosition($0) })) {
                        ForEach(controller.shelfAppearance.availablePositions) { position in Text(position.title).tag(position) }
                    }
                    Text("上下铺满屏幕宽度，左右铺满可用高度。列表还可以选择居中显示。")
                        .font(.caption).foregroundStyle(.secondary)
                    ShelfGlassControls(controller: controller)
                }
                Section("日常使用") {
                    LabeledContent("呼出快捷键", value: controller.hotkeyStatus)
                    LabeledContent("粘贴栈快捷键", value: controller.stackHotkeyStatus)
                    Toggle("暂停记录剪贴板", isOn: Binding(get: { controller.paused || !controller.privacy.allowsRecording }, set: { controller.setPaused($0) }))
                    Toggle("始终以纯文本取出文字内容", isOn: $alwaysPlainText)
                    Toggle("登录时启动", isOn: $launchAtLogin)
                        .onChange(of: launchAtLogin) { _, value in
                            do {
                                if value { try SMAppService.mainApp.register() }
                                else { try SMAppService.mainApp.unregister() }
                            } catch { loginError = error.localizedDescription }
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    Picker("历史保留", selection: $retentionDays) {
                        Text("永久").tag(0)
                        Text("30 天").tag(30)
                        Text("90 天").tag(90)
                        Text("一年").tag(365)
                    }
                    Text("收藏和分类里的内容会一直保留。改变期限后，在记录新复制时定期清理过期内容；启用同步后，删除也会同步。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("取用记录") {
                    #if DIRECT_DIST && !APP_STORE
                    DirectPastePermissionRow()
                    #else
                    Text("选中卡片后，按回车复制并收起面板。回到原 App 后，按 ⌘V 粘贴。")
                        .font(.caption).foregroundStyle(.secondary)
                    #endif
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("通用", systemImage: "slider.horizontal.3") }

            ShortcutPreferencesView(controller: controller)
                .tabItem { Label("快捷键", systemImage: "keyboard") }

            CloudSyncSettingsView(controller: controller)
                .tabItem { Label("iCloud", systemImage: "icloud") }

            PrivacySettingsView(controller: controller, excludedBundleIDs: $excludedBundleIDs)
            .tabItem { Label("隐私", systemImage: "hand.raised") }

            LibraryTransferView(controller: controller)
                .tabItem { Label("备份", systemImage: "externaldrive") }
        }
        .padding(12).frame(width: 520, height: 510)
        .alert("无法修改登录项", isPresented: Binding(get: { loginError != nil }, set: { if !$0 { loginError = nil } })) {
            Button("好") { loginError = nil }
        } message: { Text(loginError ?? "") }
    }
}

struct CloudSyncSettingsView: View {
    @Bindable var controller: AppController
    @State private var showSyncConsent = false
    @State private var syncing = false

    var body: some View {
        Form {
            Section("你的私人 iCloud") {
                LabeledContent("状态", value: controller.store.syncStatus)
                if controller.store.cloudEnabled {
                    LabeledContent("待上传", value: L10n.fmt("%lld 项", controller.store.pendingSyncCount))
                    Button(L10n.tr(syncing ? "正在同步…" : "立即同步")) {
                        syncing = true
                        Task { _ = await controller.store.synchronizeNow(); syncing = false }
                    }
                    .disabled(syncing || !controller.store.ready)
                    Text("复制后自动上传，呼出面板时检查更新。后台也会定期检查；网络异常或服务器限流时会稍后重试。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("启用 iCloud 同步（重启后生效）", isOn: Binding(get: { controller.cloudSync.enabled }, set: { value in
                    if value { showSyncConsent = true }
                    else { controller.cloudSync.setEnabled(false) }
                }))
                .disabled(!controller.store.cloudConfigured)
                if controller.cloudSync.enabled != controller.store.cloudEnabled {
                    Text(L10n.tr(controller.store.cloudEnabled ? "关闭请求已保存。当前仍在同步，请退出并重新打开小贴以停止同步。" : "启用请求已保存。退出并重新打开小贴后开始同步。"))
                        .foregroundStyle(.orange)
                }
                if !controller.store.cloudConfigured {
                    Text("当前是本地版本。启用同步需要安装已配置 iCloud 签名的构建，配置方法见项目的 iCloud 说明。")
                        .foregroundStyle(.secondary)
                }
                Text("启用后，已有及新记录的文字、图片、富文本、来源、设备名称、收藏与分类将同步到 Apple CloudKit 私人数据库。文件卡片保存引用，不上传原文件；其他 Mac 上的路径可能无效。关闭同步不会删除云端或本机副本。无需注册小贴账户。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .alert("将剪贴板资料同步到 iCloud？", isPresented: $showSyncConsent) {
            Button("取消", role: .cancel) { }
            Button("同意并启用") { controller.cloudSync.setEnabled(true) }
        } message: {
            Text("重新打开小贴后，现有及今后的记录（含文字、原始图片、富文本、识别文字、来源、设备名称、收藏和分类）将上传到你登录的 Apple 账户的私人 CloudKit 数据库，并与使用相同账户的小贴同步。复制内容可能含敏感信息，请先删除不希望上传的资料。开发者不接收这些内容。关闭同步不删除云端副本；云端删除须在同步启用时执行并等待各设备完成。")
        }
    }
}

#if DIRECT_DIST && !APP_STORE
struct DirectPastePermissionRow: View {
    @State private var authorized = DirectPasteService.isAuthorized
    private let timer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("回车直接粘贴") {
                HStack(spacing: 6) {
                    Circle().fill(authorized ? Color.green : Color.orange).frame(width: 7, height: 7)
                    Text(L10n.tr(authorized ? "已开启" : "未授权（当前仅复制）"))
                        .foregroundStyle(authorized ? .primary : .secondary)
                }
            }
            if !authorized {
                HStack(spacing: 10) {
                    Button("一键授权辅助功能…") {
                        _ = DirectPasteService.requestAccess(prompt: true)
                        DirectPasteService.openAccessibilitySettings()
                    }
                    .buttonStyle(.borderedProminent)
                    Button("打开辅助功能设置") {
                        DirectPasteService.openAccessibilitySettings()
                    }
                }
                Text("授予「小贴官网版」辅助功能权限后，回车将直接粘贴到原输入框（生效无需重启）。若升级后列表里已有勾选但仍显示未授权，请先选中旧条目点「-」移除后再重新勾选。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("已获得辅助功能权限。选中卡片后按回车即可直接粘贴到原应用，⌘C 仅复制。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { authorized = DirectPasteService.isAuthorized }
        .onReceive(timer) { _ in
            let current = DirectPasteService.isAuthorized
            if current != authorized { authorized = current }
        }
    }
}
#endif
