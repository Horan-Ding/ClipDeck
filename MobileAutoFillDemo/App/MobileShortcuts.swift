import AppIntents

/// A fresh read on each invocation. Returned text is used by the system's native
/// Choose from List action; no app switch or clipboard read is necessary.
struct GetRecentClipsIntent: AppIntent {
    static let title: LocalizedStringResource = "获取最近小贴"
    static let description = IntentDescription("读取手机上当前可用的小贴文字记录，按最近更新排序。不会打开 App，也不会自动粘贴。")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "最多条数", default: 30)
    var limit: Int

    func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        let snapshot = try MobileLibraryStore.read()
        let values = snapshot.cards.prefix(min(max(limit, 1), 100)).map(\.text)
        return .result(value: Array(values))
    }
}

struct MobileClipShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GetRecentClipsIntent(), phrases: ["获取\(.applicationName)的最近记录"],
                    shortTitle: "获取最近小贴", systemImageName: "rectangle.stack")
    }
}
