import AppKit
import SwiftUI
import os

@main
struct ClipDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene {
        Settings { PreferencesView(controller: delegate.controller) }
            .commands {
                CommandGroup(after: .appInfo) {
                    Button("显示/收起剪贴板") { delegate.controller.toggleShelf() }
                        .keyboardShortcut(delegate.controller.bindings.activate.menuShortcut)
                }
                CommandGroup(replacing: .appSettings) {
                    Button("设置…") { delegate.controller.openSettings() }
                        .keyboardShortcut(",", modifiers: .command)
                }
                CommandGroup(replacing: .undoRedo) {
                    Button(L10n.tr("撤销") + (delegate.controller.store.undoActionName.map { " " + $0 } ?? "")) {
                        delegate.controller.performHistory()
                    }.keyboardShortcut("z", modifiers: .command)
                    Button(L10n.tr("重做") + (delegate.controller.store.redoActionName.map { " " + $0 } ?? "")) {
                        delegate.controller.performHistory(redoing: true)
                    }.keyboardShortcut("z", modifiers: [.command, .shift])
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller: AppController = {
        #if COMMERCE_CANDIDATE
        if ProcessInfo.processInfo.environment["XIAOTIE_COMMERCE_TEST_HOST"] == "1" {
            return AppController(demo: true)
        }
        #endif
        #if APP_STORE || (DIRECT_DIST && DIRECT_LICENSE && !DIRECT_LICENSE_CANDIDATE)
        return AppController(demo: false)
        #else
        #if SANDBOX_CANDIDATE
        let acceptanceDemo = SandboxCandidateAcceptance.usesDemo
        #else
        let acceptanceDemo = false
        #endif
        return AppController(demo: acceptanceDemo || ProcessInfo.processInfo.arguments.contains("--demo"))
        #endif
    }()
    private var statusItem: NSStatusItem?
    private let cloudPushLog = Logger(subsystem: "dev.clipdeck", category: "CloudPush")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        #if APP_STORE || (DIRECT_DIST && DIRECT_LICENSE && !DIRECT_LICENSE_CANDIDATE)
        let demo = false
        #else
        let demo = ProcessInfo.processInfo.arguments.contains("--demo")
        #endif
        controller.start()
        #if COMMERCE_CANDIDATE
        if ProcessInfo.processInfo.environment["XIAOTIE_COMMERCE_TEST_HOST"] == "1" { return }
        #endif
        if !demo && controller.store.cloudEnabled {
            NSApp.registerForRemoteNotifications()
        }
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: L10n.fmt("%@ 剪贴板", AppBrand.name))
        status.button?.target = self
        status.button?.action = #selector(statusClicked(_:))
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = status
        #if DIRECT_DIST && !APP_STORE
        if !demo && DirectPasteClient.runningHelper() == nil {
            DirectPasteClient.startHelper()
        }
        #endif
        #if SANDBOX_CANDIDATE
        if SandboxCandidateAcceptance.startIfRequested(controller: controller) { return }
        #endif
        if demo || ProcessInfo.processInfo.arguments.contains("--show") { controller.showShelf() }
        if !demo && !controller.privacy.allowsRecording { controller.openRecordingNotice() }
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        // CloudKit manages its subscriptions; no device token leaves this app for a developer server.
        cloudPushLog.info("Registered for silent CloudKit notifications")
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        let value = error as NSError
        cloudPushLog.error("CloudKit notification registration failed: \(value.domain, privacy: .public) \(value.code)")
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        cloudPushLog.info("Received a remote notification")
        #if SANDBOX_CANDIDATE
        if SandboxCandidateAcceptance.mode == "cloud" { SandboxCloudAcceptance.receivePush(); return }
        #endif
        controller.store.requestSync()
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: L10n.fmt("打开 %@", AppBrand.name), action: #selector(showShelf), keyEquivalent: "")
            menu.addItem(withTitle: L10n.tr("粘贴栈"), action: #selector(toggleStack), keyEquivalent: "")
            menu.addItem(withTitle: L10n.tr(!controller.privacy.allowsRecording ? "启用记录…" : controller.paused ? "继续记录" : "暂停记录"), action: #selector(togglePause), keyEquivalent: "")
            #if DIRECT_DIST && !APP_STORE
            menu.addItem(withTitle: L10n.tr("启动直贴助手…"), action: #selector(startPasteHelper), keyEquivalent: "")
            #endif
            menu.addItem(withTitle: L10n.tr("设置…"), action: #selector(settings), keyEquivalent: ",")
            menu.addItem(.separator())
            menu.addItem(withTitle: L10n.fmt("退出 %@", AppBrand.name), action: #selector(quit), keyEquivalent: "q")
            menu.items.forEach { $0.target = self }
            statusItem?.menu = menu
            sender.performClick(nil)
            statusItem?.menu = nil
        } else { controller.toggleShelf() }
    }

    @objc private func showShelf() { controller.showShelf() }
    @objc private func toggleStack() { controller.toggleStack() }
    @objc private func togglePause() { controller.toggleRecordingPause() }
    #if DIRECT_DIST && !APP_STORE
    @objc private func startPasteHelper() { DirectPasteClient.startHelper() }
    #endif
    @objc private func settings() { controller.openSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        controller.flushPendingCopiedClips()
        controller.commerce.stop()
        try? controller.store.close()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let editor = controller.editorWindow, editor.isVisible, editor.session?.changed == true else { return .terminateNow }
        editor.makeKeyAndOrderFront(nil)
        editor.confirmClose { accepted in sender.reply(toApplicationShouldTerminate: accepted) }
        return .terminateLater
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller.showShelf()
        return true
    }
}
