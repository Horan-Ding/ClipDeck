import AppKit
import SwiftUI

struct CommerceView: View {
    @Bindable var commerce: CommerceController
    #if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
    @State private var activationCode = ""
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: commerce.state == .purchased ? "checkmark.seal.fill" : "square.stack.3d.up.fill")
                        .font(.system(size: 32)).foregroundStyle(ShelfPalette.accent)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("让复制过的内容，随时可用").font(.title2.bold())
                        Text(commerce.statusText).foregroundStyle(.secondary)
                    }
                }
                #if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
                Text("官网版首次打开起免费体验 7 天。使用兑换码永久解锁，授权绑定当前 iCloud 账号。")
                    .foregroundStyle(.secondary)
                if commerce.state != .purchased {
                    TextField("兑换码", text: $activationCode)
                        .accessibilityIdentifier("websiteLicense.code")
                    Button("兑换并解锁") {
                        let code = activationCode.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task {
                            await commerce.checkDirectLicense(code: code, interactive: true)
                            if commerce.state == .purchased { activationCode = "" }
                        }
                    }
                    .disabled(activationCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || commerce.busy)
                    .accessibilityIdentifier("websiteLicense.redeem")
                }
                HStack {
                    Button("恢复授权") { Task { await commerce.checkDirectLicense(interactive: true) } }
                        .disabled(commerce.busy)
                        .accessibilityIdentifier("websiteLicense.restore")
                    if commerce.busy { ProgressView().controlSize(.small) }
                }
                if let message = commerce.message { Text(message).foregroundStyle(.secondary) }
                Text("试用到期后仍可查看、搜索、手动复制、导出和删除历史。")
                    .font(.caption).foregroundStyle(.secondary)
                #else
                if commerce.enabled {
                    Text("完整体验图文记录、编辑整理、粘贴栈与私人 iCloud 同步。试用 14 天，到期不会自动扣费；一次购买后永久解锁，无订阅。")
                        .fixedSize(horizontal: false, vertical: true)
                    if case .trial(let end) = commerce.state {
                        LabeledContent("试用截止", value: end.formatted(date: .abbreviated, time: .shortened))
                    }
                    if commerce.state != .purchased {
                        if commerce.state == .notStarted {
                            Button("开始 14 天免费试用") { Task { await commerce.purchase(.trial) } }
                                .disabled(commerce.offer(.trial) == nil || commerce.busy)
                                .accessibilityIdentifier("commerce.startTrial")
                        }
                        Button { Task { await commerce.purchase(.lifetime) } } label: {
                            Text(commerce.offer(.lifetime).map { L10n.fmt("永久解锁 · %@", $0.displayPrice) } ?? L10n.tr("永久解锁 · 暂未读取到价格"))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(commerce.offer(.lifetime) == nil || commerce.busy)
                        .accessibilityIdentifier("commerce.buyLifetime")
                    }
                    HStack {
                        Button("恢复购买") { Task { await commerce.restore() } }
                            .accessibilityIdentifier("commerce.restore")
                        Button("重新检查") { Task { await commerce.refresh(); await commerce.loadProducts() } }
                        if commerce.busy || commerce.loadingProducts { ProgressView().controlSize(.small) }
                    }.disabled(commerce.busy)
                    if let message = commerce.message {
                        Text(message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                            .accessibilityIdentifier("commerce.message")
                    }
                    Divider()
                    Text("试用到期或购买撤销后，历史不会被删除：仍可查看、搜索、复制、导出和删除。新增记录、编辑整理和粘贴栈需要解锁。已有资料的同步和删除传播继续工作。")
                        .font(.callout).foregroundStyle(.secondary)
                    Text("购买及试用由 Apple 处理，开始时间和已购状态随 App Store 购买账户恢复；iCloud 使用设备登录的 Apple 账户，两者可能不同。购买不会自动启用剪贴板记录或 iCloud。首次开始试用及购买需要联网。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("当前自用版本保持不限时。商店版本提供 14 天免费试用和一次买断。")
                        .foregroundStyle(.secondary)
                }
                #endif
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(minHeight: 380)
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityIdentifier("commerce.screen")
    }
}

extension AppController {
    func openPurchase() {
        hideShelf(restoreFocus: false); hidePreview()
        if purchaseWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 510, height: 540),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            #if DIRECT_LICENSE && DIRECT_DIST && !APP_STORE
            window.title = L10n.tr("小贴 · 试用与授权")
            #else
            window.title = L10n.tr("小贴 · 试用与购买")
            #endif
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: CommerceView(commerce: commerce))
            purchaseWindow = window
        }
        purchaseWindow?.center(); purchaseWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true); commerce.start()
    }

    @discardableResult func requirePaidFeature() -> Bool {
        commerce.tick()
        guard commerce.allowsPaidFeatures else { openPurchase(); return false }
        return true
    }
}
