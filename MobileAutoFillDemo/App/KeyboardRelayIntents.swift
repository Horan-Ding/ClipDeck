import AppIntents
import Foundation

/// Hidden until a physical-device test proves the standard-access transport.
struct PrepareKeyboardInsertionIntent: AppIntent {
    static let title: LocalizedStringResource = "准备小贴键盘填入（实验）"
    static let description = IntentDescription("仅为当前已激活的小贴键盘准备短期会话；不切换输入法，不改变输入框。")
    static let openAppWhenRun = false
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let token = try await KeyboardRelayClient.shared.prepare()
        return .result(value: token.uuidString)
    }
}

struct FillPreparedKeyboardTextIntent: AppIntent {
    static let title: LocalizedStringResource = "通过小贴键盘填入（实验）"
    static let description = IntentDescription("仅向先前准备的同一活动输入框填入一次；输入位置变化、超时或未确认时会报错。")
    static let openAppWhenRun = false
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "会话") var sessionToken: String
    @Parameter(title: "文字") var text: String

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        guard let token = UUID(uuidString: sessionToken) else { throw KeyboardRelayError.invalidRequest }
        try await KeyboardRelayClient.shared.commit(sessionToken: token, text: text)
        return .result(value: true)
    }
}
