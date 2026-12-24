import AuthenticationServices
import SwiftUI
import UIKit
import os

@MainActor
final class CredentialProviderViewController: ASCredentialProviderViewController {
    private let log = Logger(subsystem: "dev.clipdeck.mobile-autofill-demo", category: "TextInsertion")
    private var hostingController: UIHostingController<AnyView>?
    private var acceptsTextSelection = false
    private var requestFinished = false

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .light
        view.backgroundColor = .systemBackground
        if hostingController == nil {
            display(standbyView)
        }
    }

    override func prepareInterfaceForUserChoosingTextToInsert() {
        loadViewIfNeeded()
        acceptsTextSelection = true
        requestFinished = false
        log.info("System requested the demo text insertion picker")
        displayTextPicker()
    }

    private func displayTextPicker(notice: String? = nil) {
        display(DemoTextPicker(onSelect: { [weak self] snippet in
            self?.insert(snippet)
        }, onCancel: { [weak self] in
            self?.cancelTextSelection()
        }, notice: notice))
    }

    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        rejectUnsupportedRequest()
    }

    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier],
                                        requestParameters: ASPasskeyCredentialRequestParameters) {
        rejectUnsupportedRequest()
    }

    override func prepareOneTimeCodeCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        rejectUnsupportedRequest()
    }

    override func provideCredentialWithoutUserInteraction(for credentialIdentity: ASPasswordCredentialIdentity) {
        rejectUnsupportedRequest()
    }

    override func provideCredentialWithoutUserInteraction(for credentialRequest: any ASCredentialRequest) {
        rejectUnsupportedRequest()
    }

    override func prepareInterfaceToProvideCredential(for credentialIdentity: ASPasswordCredentialIdentity) {
        rejectUnsupportedRequest()
    }

    override func prepareInterfaceToProvideCredential(for credentialRequest: any ASCredentialRequest) {
        rejectUnsupportedRequest()
    }

    override func prepareInterface(forPasskeyRegistration registrationRequest: any ASCredentialRequest) {
        rejectUnsupportedRequest()
    }

    override func performWithoutUserInteractionIfPossible(passkeyRegistration registrationRequest: ASPasskeyCredentialRequest) {
        rejectUnsupportedRequest()
    }

    override func prepareInterfaceForExtensionConfiguration() {
        loadViewIfNeeded()
        acceptsTextSelection = false
        requestFinished = false
        display(NavigationStack {
            ZStack {
                DemoBackdrop()
                ScrollView { DemoInstructions().padding(24) }
            }
            .navigationTitle("小贴填充演示")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { [weak self] in
                        guard let self, !self.requestFinished else { return }
                        self.requestFinished = true
                        self.extensionContext.completeExtensionConfigurationRequest()
                    }
                }
            }
        }.tint(DemoPalette.accent))
    }

    private func insert(_ snippet: DemoSnippet) {
        guard acceptsTextSelection, !requestFinished else { return }
        guard let fixture = MobileLibraryStore.load().first(where: { $0.id == snippet.id }),
              fixture.text == snippet.text else {
            displayTextPicker(notice: "这条记录已更新或移除，请重新选择。")
            return
        }
        requestFinished = true
        acceptsTextSelection = false
        // No library entry, host field, account, or user text is logged.
        log.info("User selected a text entry; handing text to the system")
        extensionContext.completeRequest(withTextToInsert: fixture.text, completionHandler: nil)
    }

    private func cancelTextSelection() {
        guard !requestFinished else { return }
        requestFinished = true
        acceptsTextSelection = false
        log.info("User cancelled demo text insertion")
        // ASExtensionErrorCodeUserCanceled = 1, as declared by the public SDK.
        extensionContext.cancelRequest(withError: NSError(domain: ASExtensionErrorDomain, code: 1))
    }

    private func rejectUnsupportedRequest() {
        requestFinished = true
        acceptsTextSelection = false
        log.info("Rejected a non-text request; this demo provides no credentials")
        // ASExtensionErrorCodeFailed = 0. No credential identities are ever created.
        extensionContext.cancelRequest(withError: NSError(
            domain: ASExtensionErrorDomain, code: 0,
            userInfo: [ASExtensionLocalizedFailureReasonErrorKey: "小贴填充演示只提供普通文字，不提供密码、通行密钥或验证码。"]
        ))
    }

    private var standbyView: some View {
        ZStack {
            DemoBackdrop()
            VStack(spacing: 17) {
                DemoBrandMark(size: 54)
                Text("小贴填充演示")
                    .font(.title2.bold()).foregroundStyle(DemoPalette.ink)
                Text("请从输入框的系统自动填充菜单选择小贴文字入口。")
                    .font(.callout).multilineTextAlignment(.center).foregroundStyle(DemoPalette.secondary)
                Button("取消") { [weak self] in self?.cancelTextSelection() }
                    .tint(DemoPalette.accent)
            }.padding(28)
        }
    }

    private func display<Content: View>(_ content: Content) {
        if let hostingController {
            hostingController.rootView = AnyView(content.preferredColorScheme(.light))
            return
        }
        let child = UIHostingController(rootView: AnyView(content.preferredColorScheme(.light)))
        child.view.backgroundColor = .clear
        addChild(child)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(child.view)
        NSLayoutConstraint.activate([
            child.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            child.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            child.view.topAnchor.constraint(equalTo: view.topAnchor),
            child.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        child.didMove(toParent: self)
        hostingController = child
    }
}
