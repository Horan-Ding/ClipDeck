enum AppBrand {
    #if SANDBOX_CANDIDATE
    static var name: String { L10n.tr("小贴沙盒验证") }
    #else
    static var name: String { L10n.tr("小贴") }
    #endif
}
