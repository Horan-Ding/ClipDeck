import SwiftUI

struct PrivacyPolicyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("小贴隐私政策").font(.title2.bold())
                Text(L10n.fmt("更新于 %@", PrivacyPolicy.updated)).foregroundStyle(.secondary)
                ForEach(PrivacyPolicy.sections, id: \.0) { title, text in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title).font(.headline)
                        Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
                Link("联系开发者", destination: URL(string: "mailto:" + PrivacyPolicy.email)!)
            }.font(.system(size: 13)).padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(width: 600, height: 650).background(Color(nsColor: .windowBackgroundColor))
    }
}

struct RecordingNoticeView: View {
    let controller: AppController
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("让复制过的内容，留在手边").font(.title2.bold())
            Text("启用后，小贴会后台保存你今后复制的文字、图片、链接和来源应用，以便搜索和再次粘贴。默认永久保留，可在设置修改期限。")
            Text(L10n.tr(controller.store.cloudEnabled ? "你已启用 iCloud 同步，新记录也会同步到你的 Apple 私人数据库，开发者不会收到内容。复制内容可能包含敏感信息，默认过滤不能保证覆盖所有密码或验证码。" : "当前仅保存在这台 Mac，开发者不会收到内容。复制内容可能包含敏感信息，默认过滤不能保证覆盖所有密码或验证码。"))
            Text("你可以随时暂停、撤回授权或全部删除。暂不启用也可以浏览已有记录。")
            Button("阅读完整隐私政策") { controller.openPrivacyPolicy() }
            HStack {
                Button("暂不启用") { controller.closeRecordingNotice() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("同意并启用记录") { controller.acceptRecording() }
                    .keyboardShortcut(.defaultAction)
            }.padding(.top, 8)
        }.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).padding(26).frame(width: 500).background(Color(nsColor: .windowBackgroundColor))
    }
}

struct PrivacySettingsView: View {
    @Bindable var controller: AppController
    @Binding var excludedBundleIDs: String
    @State private var confirmErase = false
    @State private var clearClipboard = false
    var body: some View {
        Form {
            Section("记录授权") {
                LabeledContent("状态", value: L10n.tr(controller.privacy.allowsRecording ? (controller.paused ? "已授权 · 当前暂停" : "已启用记录") : "尚未启用记录"))
                if controller.privacy.allowsRecording {
                    Button("撤回记录授权") { controller.withdrawRecording() }
                } else {
                    Button("了解并启用记录…") { controller.openRecordingNotice() }
                }
                Button("查看隐私政策") { controller.openPrivacyPolicy() }
                Text("小贴不会向开发者发送剪贴板内容。撤回授权会停止记录，保留现有资料。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("删除资料") {
                Toggle("删除时同时清空系统剪贴板", isOn: $clearClipboard)
                Button("全部删除并停止记录…", role: .destructive) { confirmErase = true }
                    .disabled(!controller.store.ready)
                Text("包括收藏、分类、图片、撤销记录及本机自动创建的导入前、同步迁移备份。系统、手工导出和旧版升级备份需另行管理，不承诺磁盘覆写。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("忽略的应用") {
                Text("默认忽略 1Password 和钥匙串访问，并跳过私密/临时标记。请补充其他敏感应用；无法保证过滤所有密码或验证码。")
                    .font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $excludedBundleIDs).font(.system(.body, design: .monospaced)).frame(height: 80)
                    .accessibilityLabel("不记录的应用标识")
            }
        }.formStyle(.grouped)
        .confirmationDialog("全部删除并停止记录？", isPresented: $confirmErase, titleVisibility: .visible) {
            Button("取消", role: .cancel) {}
            Button("全部删除", role: .destructive) { _ = controller.eraseLibrary(clearClipboard: clearClipboard) }
        } message: {
            Text(L10n.fmt("删除全部 %lld 条记录（含收藏）和 %lld 个分类，清理临时栈、撤销记录及本机导入前、同步迁移备份。操作无法撤销，手工导出及旧版升级备份需要另行清理。记录授权会撤回，重新启用前不会继续记录。%@", controller.store.clips.count, controller.store.boards.count, L10n.tr(clearClipboard ? "系统剪贴板也会清空。" : "系统剪贴板保持现状。")))
        }
        .alert("无法全部删除", isPresented: Binding(get: { controller.store.errorMessage != nil },
                                               set: { if !$0 { controller.store.errorMessage = nil } })) {
            Button("好") { controller.store.errorMessage = nil }
        } message: { Text(controller.store.errorMessage ?? L10n.tr("请稍后重试。")) }
    }
}
