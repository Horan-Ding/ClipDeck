enum AppBrand {
    #if SANDBOX_CANDIDATE
    static let name = "小贴沙盒验证"
    #else
    static let name = "小贴"
    #endif
}
