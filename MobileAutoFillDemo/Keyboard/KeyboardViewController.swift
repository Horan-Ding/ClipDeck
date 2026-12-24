import UIKit

/// Uses only the public text-document proxy. English suggestions operate on
/// this keyboard's in-memory word. Bounded cursor context on either side and
/// selection state validate own-edit acknowledgements and explicit replacement;
/// neither is saved or transmitted, or adopted as prediction history.
/// The system clipboard is never monitored or read.
@MainActor
final class KeyboardViewController: UIInputViewController {
    private typealias Language = KeyboardInputState.Language
    private enum Layout { case letters, numbers, symbols }
    private enum Shift { case off, once, locked }
    private enum Key {
        case character(String), punctuation(String), shift, delete, space, enter, globe
        case layout(Layout)
    }

    private let engine = PinyinEngine()
    private var inputState = KeyboardInputState()
    private var chineseContext = KeyboardChineseContext()
    private var ownEdits = KeyboardOwnEditAcknowledgement()
    private let englishSuggestions = EnglishSuggestions()
    private var performingOwnTextEdit = false
    private var relayIsActive = false
    private var relayReceiver: KeyboardRelayReceiver?
    private var observedASCIIField: Bool?
    private enum CandidateAction { case pinyin(Int), rawPinyin, english(String), prediction(String) }
    private struct Candidate {
        let text: String
        let comment: String
        let action: CandidateAction
    }
    private var visibleCandidates: [Candidate] = []
    private var language: Language = .chinese
    private var layout: Layout = .letters
    private var shift: Shift = .off
    private var lastShiftTime: TimeInterval = 0
    private var showsCards = false
    private var candidatesExpanded = false
    private var snippets: [DemoSnippet] = []
    private var deletionTask: Task<Void, Never>?
    private var cursorDragOrigin: CGFloat = 0
    private var cursorDragSteps = 0
    private var heightConstraint: NSLayoutConstraint?
    private var letterButtons: [(KeyboardKeyButton, String)] = []
    private var shiftButtons: [KeyboardKeyButton] = []
    private var globeButtons: [KeyboardKeyButton] = []
    private var returnButtons: [KeyboardKeyButton] = []
    private var spaceButtons: [KeyboardKeyButton] = []

    private let root = UIStackView()
    private let languageControl = UISegmentedControl(items: ["中文", "English"])
    private let cardsButton = UIButton(type: .system)
    private let compositionLabel = UILabel()
    private let compositionContainer = UIStackView()
    private let clearButton = UIButton(type: .system)
    private let candidateContainer = UIView()
    private let candidatePlaceholder = UILabel()
    private let expandButton = UIButton(type: .system)
    private let bodyContainer = UIView()
    private let rows = UIStackView()
    private let cardsContainer = UIStackView()
    private let cardStatus = UILabel()
    private var recordSourceStatus = ""
    private let cardEmptyState = UILabel()
    private let snippetTable = UITableView(frame: .zero, style: .plain)

    private lazy var candidateList = makeCandidateList(horizontal: true)
    private lazy var expandedCandidateList = makeCandidateList(horizontal: false)

    override func viewDidLoad() {
        super.viewDidLoad()
        inputView?.allowsSelfSizing = true
        view.backgroundColor = .systemGroupedBackground
        if !engine.available { language = .english }
        configureInterface()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: KeyboardViewController, _: UITraitCollection) in
            controller.candidateList.collectionViewLayout.invalidateLayout()
            controller.expandedCandidateList.collectionViewLayout.invalidateLayout()
            controller.updateHeight()
        }
        rebuildRows()
        updateCompositionPresentation()
        configureKeyboardRelay()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        synchronizeDocumentIdentifier()
        updateInputTraits()
        ownEdits.establishCursorBaseline(before: cursorContextBefore(), after: cursorContextAfter())
        updateKeyboardAppearance()
        updateHeight()
        if showsCards { refreshCards() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateHeight()
        for button in globeButtons { button.isHidden = !needsInputModeSwitchKey }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        synchronizeDocumentIdentifier()
        relayIsActive = true
    }

    override func viewWillDisappear(_ animated: Bool) {
        relayIsActive = false
        super.viewWillDisappear(animated)
        stopDeleting()
        // An unfinished composition is local to this visible input session.
        // In particular it must not leak into another field after a secure
        // input field causes iOS to replace this keyboard with its own.
        engine.clear()
        inputState.endWord()
        chineseContext.clear()
        ownEdits.reset()
        candidatesExpanded = false
        // A Shortcuts chooser can temporarily hide the same keyboard. Keep
        // its prepared token in memory, but never insert while this view is
        // inactive. The receiver rechecks the document and cursor on commit.
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        synchronizeDocumentIdentifier()
        updateInputTraits()
        handleHostContextChange()
        updateKeyboardAppearance()
        updateReturnKeys()
    }

    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        synchronizeDocumentIdentifier()
        handleHostContextChange()
    }

    private func configureKeyboardRelay() {
        guard relayReceiver == nil else { return }
        let receiver = KeyboardRelayReceiver(isActive: { [weak self] in
            guard let self else { return false }
            return self.relayIsActive && self.viewIfLoaded?.window != nil
        }, context: { [weak self] in
            guard let self else { return nil }
            let proxy = self.textDocumentProxy
            return KeyboardRelayCursorContext(documentIdentifier: proxy.documentIdentifier,
                                              before: self.cursorContextBefore(),
                                              after: self.cursorContextAfter(),
                                              hasText: proxy.hasText,
                                              hasSelection: proxy.selectedText?.isEmpty == false)
        }, hasPendingPinyin: { [weak self] in
            self?.engine.composition.isEmpty == false
        }, insert: { [weak self] text in
            guard let self else { return }
            self.stopDeleting()
            self.engine.clear()
            self.inputState.endWord()
            self.chineseContext.clear()
            self.candidatesExpanded = false
            self.insertHostText(text)
            self.updateCompositionPresentation()
        })
        relayReceiver = receiver
        receiver.start()
        // The receiver owns cancellation in its deinit. Its callbacks capture
        // this controller weakly; no cross-actor controller deinit is needed.
    }

    private func configureInterface() {
        root.axis = .vertical
        root.spacing = 5
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 5),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -5),
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            root.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -4)
        ])

        let toolbar = UIStackView()
        toolbar.axis = .horizontal
        toolbar.alignment = .center
        toolbar.spacing = 8
        toolbar.heightAnchor.constraint(equalToConstant: 36).isActive = true
        let brand = UILabel()
        brand.text = "小贴"
        brand.font = .preferredFont(forTextStyle: .caption1)
        brand.textColor = .secondaryLabel
        brand.setContentHuggingPriority(.required, for: .horizontal)
        languageControl.selectedSegmentIndex = language == .chinese ? 0 : 1
        languageControl.accessibilityLabel = "输入语言"
        languageControl.accessibilityIdentifier = "keyboard.language"
        languageControl.addAction(UIAction { [weak self] _ in self?.changeLanguage() }, for: .valueChanged)
        languageControl.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        languageControl.widthAnchor.constraint(greaterThanOrEqualToConstant: 122).isActive = true
        var recordsConfiguration = UIButton.Configuration.tinted()
        recordsConfiguration.title = "记录"
        recordsConfiguration.image = UIImage(systemName: "doc.on.clipboard")
        recordsConfiguration.imagePadding = 4
        recordsConfiguration.cornerStyle = .medium
        recordsConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8)
        cardsButton.configuration = recordsConfiguration
        cardsButton.tintColor = .systemTeal
        cardsButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        cardsButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 72).isActive = true
        cardsButton.accessibilityLabel = "复制记录"
        cardsButton.accessibilityIdentifier = "keyboard.cards"
        cardsButton.addAction(UIAction { [weak self] _ in self?.toggleCards() }, for: .touchUpInside)
        cardsButton.setContentHuggingPriority(.required, for: .horizontal)
        let hide = UIButton(type: .system)
        hide.setImage(UIImage(systemName: "keyboard.chevron.compact.down"), for: .normal)
        hide.accessibilityLabel = "收起键盘"
        hide.widthAnchor.constraint(equalToConstant: 32).isActive = true
        hide.addAction(UIAction { [weak self] _ in
            self?.relayReceiver?.invalidatePreparedSession()
            self?.commitPendingComposition(preferCandidate: false)
            self?.inputState.endWord()
            self?.dismissKeyboard()
        }, for: .touchUpInside)
        [brand, languageControl, UIView(), cardsButton, hide].forEach(toolbar.addArrangedSubview)
        root.addArrangedSubview(toolbar)

        let composition = compositionContainer
        [compositionLabel, clearButton].forEach(composition.addArrangedSubview)
        composition.axis = .horizontal
        composition.alignment = .center
        activateCollapsibleSize(composition.heightAnchor.constraint(equalToConstant: 21))
        compositionLabel.font = .preferredFont(forTextStyle: .subheadline)
        compositionLabel.adjustsFontForContentSizeCategory = true
        compositionLabel.adjustsFontSizeToFitWidth = true
        compositionLabel.minimumScaleFactor = 0.7
        compositionLabel.accessibilityIdentifier = "keyboard.composition"
        clearButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearButton.tintColor = .secondaryLabel
        clearButton.accessibilityLabel = "取消当前拼音"
        activateCollapsibleSize(clearButton.widthAnchor.constraint(equalToConstant: 32))
        clearButton.addAction(UIAction { [weak self] _ in
            self?.engine.clear()
            self?.chineseContext.clear()
            self?.candidatesExpanded = false
            self?.updateCompositionPresentation()
        }, for: .touchUpInside)
        root.addArrangedSubview(composition)

        activateCollapsibleSize(candidateContainer.heightAnchor.constraint(equalToConstant: 43))
        candidateList.translatesAutoresizingMaskIntoConstraints = false
        candidatePlaceholder.translatesAutoresizingMaskIntoConstraints = false
        candidatePlaceholder.font = .preferredFont(forTextStyle: .caption1)
        candidatePlaceholder.textColor = .secondaryLabel
        candidatePlaceholder.adjustsFontSizeToFitWidth = true
        candidatePlaceholder.minimumScaleFactor = 0.7
        expandButton.translatesAutoresizingMaskIntoConstraints = false
        expandButton.accessibilityLabel = "展开候选词"
        expandButton.accessibilityIdentifier = "keyboard.expandCandidates"
        expandButton.addAction(UIAction { [weak self] _ in
            guard let self, !self.visibleCandidates.isEmpty else { return }
            self.candidatesExpanded.toggle()
            self.updateCompositionPresentation()
        }, for: .touchUpInside)
        [candidateList, candidatePlaceholder, expandButton].forEach(candidateContainer.addSubview)
        NSLayoutConstraint.activate([
            candidateList.leadingAnchor.constraint(equalTo: candidateContainer.leadingAnchor),
            candidateList.topAnchor.constraint(equalTo: candidateContainer.topAnchor),
            candidateList.bottomAnchor.constraint(equalTo: candidateContainer.bottomAnchor),
            candidateList.trailingAnchor.constraint(equalTo: expandButton.leadingAnchor, constant: -3),
            expandButton.trailingAnchor.constraint(equalTo: candidateContainer.trailingAnchor),
            expandButton.centerYAnchor.constraint(equalTo: candidateContainer.centerYAnchor),
            expandButton.widthAnchor.constraint(equalToConstant: 32),
            expandButton.heightAnchor.constraint(equalToConstant: 40),
            candidatePlaceholder.leadingAnchor.constraint(equalTo: candidateContainer.leadingAnchor, constant: 7),
            candidatePlaceholder.trailingAnchor.constraint(equalTo: candidateContainer.trailingAnchor, constant: -7),
            candidatePlaceholder.centerYAnchor.constraint(equalTo: candidateContainer.centerYAnchor)
        ])
        root.addArrangedSubview(candidateContainer)

        rows.axis = .vertical
        rows.spacing = 6
        rows.distribution = .fillEqually
        [rows, expandedCandidateList, cardsContainer].forEach { child in
            child.translatesAutoresizingMaskIntoConstraints = false
            bodyContainer.addSubview(child)
            NSLayoutConstraint.activate([
                child.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
                child.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
                child.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
                child.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor)
            ])
        }
        configureCards()
        root.addArrangedSubview(bodyContainer)
        root.setCustomSpacing(7, after: candidateContainer)
    }

    private func configureCards() {
        cardsContainer.axis = .vertical
        cardsContainer.spacing = 4
        let header = UIStackView()
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 8
        let title = UILabel()
        title.text = "复制记录"
        title.font = .preferredFont(forTextStyle: .headline)
        let returnToTyping = UIButton(type: .system)
        returnToTyping.setTitle("返回输入", for: .normal)
        returnToTyping.setImage(UIImage(systemName: "keyboard"), for: .normal)
        returnToTyping.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        returnToTyping.accessibilityIdentifier = "keyboard.records.close"
        returnToTyping.addAction(UIAction { [weak self] _ in
            self?.showsCards = false
            self?.updateCompositionPresentation()
        }, for: .touchUpInside)
        [title, UIView(), returnToTyping].forEach(header.addArrangedSubview)
        header.heightAnchor.constraint(equalToConstant: 34).isActive = true
        cardsContainer.addArrangedSubview(header)
        let status = UIStackView()
        status.axis = .horizontal
        status.alignment = .center
        status.spacing = 8
        cardStatus.font = .preferredFont(forTextStyle: .caption1)
        cardStatus.textColor = .secondaryLabel
        cardStatus.numberOfLines = 3
        cardStatus.adjustsFontForContentSizeCategory = true
        let refresh = UIButton(type: .system)
        refresh.setImage(UIImage(systemName: "arrow.clockwise"), for: .normal)
        refresh.widthAnchor.constraint(equalToConstant: 38).isActive = true
        refresh.heightAnchor.constraint(equalToConstant: 32).isActive = true
        refresh.accessibilityLabel = "刷新复制记录"
        refresh.addAction(UIAction { [weak self] _ in self?.refreshCards() }, for: .touchUpInside)
        [cardStatus, refresh].forEach(status.addArrangedSubview)
        cardsContainer.addArrangedSubview(status)
        snippetTable.backgroundColor = .clear
        snippetTable.separatorColor = .separator
        snippetTable.keyboardDismissMode = .none
        snippetTable.rowHeight = UITableView.automaticDimension
        snippetTable.estimatedRowHeight = 82
        snippetTable.register(KeyboardSnippetCell.self, forCellReuseIdentifier: KeyboardSnippetCell.reuseIdentifier)
        snippetTable.dataSource = self
        snippetTable.delegate = self
        snippetTable.accessibilityIdentifier = "keyboard.snippets"
        cardEmptyState.text = "还没有复制记录\n到小贴 App 添加或同步文字，再回到这里刷新。"
        cardEmptyState.numberOfLines = 0
        cardEmptyState.textAlignment = .center
        cardEmptyState.textColor = .secondaryLabel
        cardEmptyState.font = .preferredFont(forTextStyle: .callout)
        cardsContainer.addArrangedSubview(snippetTable)
    }

    private func activateCollapsibleSize(_ constraint: NSLayoutConstraint) {
        // UIStackView adds a required zero dimension for hidden arranged
        // subviews. Let that collapse win over our normal visible size.
        constraint.priority = .init(999)
        constraint.isActive = true
    }

    private func makeCandidateList(horizontal: Bool) -> UICollectionView {
        let flow = UICollectionViewFlowLayout()
        flow.scrollDirection = horizontal ? .horizontal : .vertical
        flow.minimumLineSpacing = horizontal ? 1 : 6
        flow.minimumInteritemSpacing = 3
        flow.sectionInset = .zero
        let result = UICollectionView(frame: .zero, collectionViewLayout: flow)
        result.backgroundColor = .clear
        result.showsHorizontalScrollIndicator = false
        result.showsVerticalScrollIndicator = !horizontal
        result.register(KeyboardCandidateCell.self, forCellWithReuseIdentifier: KeyboardCandidateCell.reuseIdentifier)
        result.dataSource = self
        result.delegate = self
        result.accessibilityIdentifier = horizontal ? "keyboard.candidates" : "keyboard.allCandidates"
        return result
    }

    private func updateHeight() {
        let landscape = view.bounds.width > 600
        let largeText = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let height: CGFloat = (landscape ? 270 : 344) + (largeText ? 28 : 0)
        if let heightConstraint {
            if heightConstraint.constant != height { heightConstraint.constant = height }
        } else {
            let constraint = view.heightAnchor.constraint(equalToConstant: height)
            constraint.priority = .init(999)
            constraint.isActive = true
            heightConstraint = constraint
        }
    }

    private func updateKeyboardAppearance() {
        switch textDocumentProxy.keyboardAppearance {
        case .dark: overrideUserInterfaceStyle = .dark
        case .light: overrideUserInterfaceStyle = .light
        default: overrideUserInterfaceStyle = .unspecified
        }
    }

    private func synchronizeDocumentIdentifier() {
        // The public opaque identifier distinguishes fields without exposing
        // any document contents or inspecting text around the cursor.
        let identifier = textDocumentProxy.documentIdentifier
        if inputState.synchronizeDocument(identifier) {
            relayReceiver?.invalidatePreparedSession()
            stopDeleting()
            engine.clear()
            inputState.endWord()
            chineseContext.clear()
            ownEdits.reset()
            ownEdits.establishCursorBaseline(before: cursorContextBefore(), after: cursorContextAfter())
            candidatesExpanded = false
            if isViewLoaded { updateCompositionPresentation() }
        }
    }

    private func rebuildRows() {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        letterButtons.removeAll()
        shiftButtons.removeAll()
        globeButtons.removeAll()
        returnButtons.removeAll()
        spaceButtons.removeAll()
        let latinPunctuation = language == .english || isASCIIField
        switch layout {
        case .letters:
            addRow(Array("qwertyuiop").map { (.character(String($0)), 1.0) })
            addRow(Array("asdfghjkl").map { (.character(String($0)), 1.0) }, insetUnits: 0.5)
            addRow([(.shift, 1.25)] + Array("zxcvbnm").map { (.character(String($0)), 1.0) } + [(.delete, 1.25)])
        case .numbers:
            addRow(Array("1234567890").map { (.character(String($0)), 1.0) })
            addRow(["-", "/", ":", ";", "(", ")", latinPunctuation ? "$" : "¥", "&", "@", "\""].map { (.punctuation($0), 1.0) })
            let punctuation = latinPunctuation ? [".", ",", "?", "!", "'", "_"] : ["。", "，", "、", "？", "！", "'"]
            addRow([(.layout(.symbols), 1.45)] + punctuation.map { (.punctuation($0), 1.0) } + [(.delete, 1.45)])
        case .symbols:
            addRow(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="].map { (.punctuation($0), 1.0) })
            addRow(["_", "\\", "|", "~", "<", ">", "$", "€", "£", "·"].map { (.punctuation($0), 1.0) })
            let punctuation = latinPunctuation ? [".", ",", "?", "!", "'", "\""] : ["…", "—", "《", "》", "「", "」"]
            addRow([(.layout(.numbers), 1.45)] + punctuation.map { (.punctuation($0), 1.0) } + [(.delete, 1.45)])
        }
        let comma = latinPunctuation ? "," : "，"
        let period = latinPunctuation ? "." : "。"
        let switchKey: Key = layout == .letters ? .layout(.numbers) : .layout(.letters)
        addRow([(switchKey, 1.2), (.globe, 0.9), (.punctuation(comma), 0.8),
                (.space, 3.5), (.punctuation(period), 0.8), (.enter, 1.65)])
        updateShiftKeys()
        updateReturnKeys()
    }

    private func addRow(_ keys: [(Key, Double)], insetUnits: Double = 0) {
        guard !keys.isEmpty else { return }
        let items = keys.map { key, units in
            let collapsible: Bool
            if case .globe = key { collapsible = true } else { collapsible = false }
            return KeyboardRowLayout.Item(view: makeKey(key), units: CGFloat(units), canCollapse: collapsible)
        }
        let row = KeyboardRowLayout.makeRow(items, insetUnits: CGFloat(insetUnits))
        rows.addArrangedSubview(row)
    }

    private func makeKey(_ key: Key) -> KeyboardKeyButton {
        let button = KeyboardKeyButton(frame: .zero)
        switch key {
        case .character(let value):
            button.setTitle(value, for: .normal)
            button.showsKeyPreview = true
            if value.first?.isLetter == true { letterButtons.append((button, value)) }
            button.accessibilityIdentifier = "keyboard.key.\(value)"
        case .punctuation(let value):
            button.setTitle(value, for: .normal)
            button.showsKeyPreview = true
        case .shift:
            button.isUtilityKey = true
            shiftButtons.append(button)
            button.accessibilityLabel = "大写，连续点两次锁定"
            button.accessibilityIdentifier = "keyboard.shift"
        case .delete:
            button.isUtilityKey = true
            button.setImage(UIImage(systemName: "delete.left"), for: .normal)
            button.accessibilityLabel = "删除，按住连续删除"
            button.accessibilityIdentifier = "keyboard.delete"
            button.addAction(UIAction { [weak self] _ in self?.startDeleting() }, for: .touchDown)
            button.addAction(UIAction { [weak self] _ in self?.stopDeleting() },
                             for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
            button.accessibilityAction = { [weak self] in self?.deleteBackward() }
            return button
        case .space:
            spaceButtons.append(button)
            button.setTitle(language == .chinese ? "空格 / 选词" : "space", for: .normal)
            button.titleLabel?.font = .preferredFont(forTextStyle: .body)
            button.accessibilityLabel = language == .chinese ? "空格，有拼音时输入第一个候选词" : "空格"
            button.accessibilityIdentifier = "keyboard.space"
            button.accessibilityHint = "没有待选拼音时，按住并左右滑动可以移动光标"
            let cursorGesture = UILongPressGestureRecognizer(target: self, action: #selector(moveCursor(_:)))
            cursorGesture.minimumPressDuration = 0.35
            cursorGesture.allowableMovement = 18
            cursorGesture.name = "keyboard.cursor"
            cursorGesture.delegate = self
            button.addGestureRecognizer(cursorGesture)
        case .enter:
            button.isUtilityKey = true
            button.titleLabel?.font = .preferredFont(forTextStyle: .body)
            button.accessibilityIdentifier = "keyboard.return"
            returnButtons.append(button)
        case .globe:
            button.isUtilityKey = true
            button.setImage(UIImage(systemName: "globe"), for: .normal)
            button.accessibilityLabel = "切换键盘，按住选择输入法"
            button.accessibilityIdentifier = "keyboard.globe"
            globeButtons.append(button)
            button.addAction(UIAction { [weak self] _ in
                self?.relayReceiver?.invalidatePreparedSession()
                self?.commitPendingComposition(preferCandidate: false)
                self?.inputState.endWord()
            }, for: .touchDown)
            button.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
            button.accessibilityAction = { [weak self] in
                self?.relayReceiver?.invalidatePreparedSession()
                self?.commitPendingComposition(preferCandidate: false)
                self?.inputState.endWord()
                self?.advanceToNextInputMode()
            }
            return button
        case .layout(let destination):
            button.isUtilityKey = true
            button.setTitle(destination == .letters ? "ABC" : (destination == .numbers ? "123" : "#+="), for: .normal)
            button.titleLabel?.font = .preferredFont(forTextStyle: .body)
        }
        button.addAction(UIAction { [weak self] _ in self?.handle(key) }, for: .touchUpInside)
        return button
    }

    private func handle(_ key: Key) {
        synchronizeDocumentIdentifier()
        switch key {
        case .character, .punctuation, .delete, .space, .enter:
            relayReceiver?.invalidatePreparedSession()
        case .shift, .layout, .globe: break
        }
        switch key {
        case .character(let value):
            if layout == .letters, value.first?.isLetter == true {
                let rendered = shift == .off ? value : value.uppercased()
                switch inputState.routeLetter(rendered, language: language,
                                              pendingPinyin: engine.composition, forceASCII: isASCIIField) {
                case .pinyin(let spelling):
                    guard engine.available else {
                        compositionLabel.text = "中文引擎暂不可用，请切换 English。"
                        return
                    }
                    acceptPinyin(spelling)
                case .literal(let text):
                    // The route includes any pending lowercase prefix, e.g.
                    // the i in iPhone. Preserve it as Latin, never as Hanzi.
                    engine.clear()
                    chineseContext.clear()
                    insertHostText(text)
                }
                if shift == .once { shift = .off; updateShiftKeys() }
            } else {
                commitPendingComposition(preferCandidate: true)
                chineseContext.clear()
                insertHostText(value)
                if inputState.isLiteralWord && KeyboardInputState.isWordContinuation(value) {
                    inputState.appendLiteral(value)
                } else { inputState.endWord() }
                if shift == .once { shift = .off; updateShiftKeys() }
            }
        case .punctuation(let value):
            if inputState.isLiteralWord && KeyboardInputState.isWordContinuation(value) {
                insertHostText(value)
                inputState.appendLiteral(value)
            } else if value == "'", language == .chinese, !engine.composition.isEmpty {
                acceptPinyin("'")
                layout = .letters
                rebuildRows()
            } else {
                commitPendingComposition(preferCandidate: true)
                insertHostText(value)
                inputState.endWord()
                chineseContext.clear()
            }
        case .space:
            let hadPinyin = !engine.composition.isEmpty
            if !engine.composition.isEmpty {
                if !engine.candidates.isEmpty { chooseCandidate(at: 0) }
                else { insertRawComposition() }
            } else { insertHostText(" ") }
            inputState.endWord()
            if !hadPinyin { chineseContext.clear() }
        case .enter:
            if !engine.composition.isEmpty { insertRawComposition() }
            else {
                // No host buttons or send actions are invoked. The host owns
                // its handling of a newline, just as with other keyboards.
                insertHostText("\n")
            }
            inputState.endWord()
            chineseContext.clear()
        case .shift:
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastShiftTime < 0.32 { shift = .locked }
            else { shift = shift == .off ? .once : .off }
            lastShiftTime = now
            updateShiftKeys()
        case .layout(let destination):
            // Keep an unfinished pinyin composition available when opening
            // numbers, so an apostrophe can separate xi'an-style syllables.
            layout = destination
            rebuildRows()
        case .delete: deleteBackward()
        case .globe: break // Handled by UIInputViewController's public menu.
        }
        updateCompositionPresentation()
    }

    private func changeLanguage() {
        commitPendingComposition(preferCandidate: false)
        inputState.endWord()
        chineseContext.clear()
        let requested: Language = languageControl.selectedSegmentIndex == 0 ? .chinese : .english
        if requested == .chinese, !engine.available {
            languageControl.selectedSegmentIndex = 1
            language = .english
        } else { language = requested }
        shift = .off
        candidatesExpanded = false
        layout = .letters
        rebuildRows()
        updateCompositionPresentation()
    }

    private func acceptPinyin(_ value: String) {
        let text = KeyboardPinyinCommit.accept(value, into: engine)
        if !text.isEmpty { insertHostText(text); chineseContext.appendCommitted(text) }
    }

    private func toggleCards() {
        showsCards.toggle()
        candidatesExpanded = false
        if showsCards { refreshCards() }
        updateCompositionPresentation()
    }

    private func refreshCards() {
        if MobileLibraryStore.sharedContainerAvailable {
            do {
                snippets = try MobileLibraryStore.read().cards
                let isDemoOnly = !snippets.isEmpty && snippets.allSatisfy { $0.origin == .demo }
                recordSourceStatus = isDemoOnly
                    ? "当前是演示记录 · 在小贴 App 添加或同步文字后刷新"
                    : "\(snippets.count) 条手机记录 · 点选直接输入"
                cardEmptyState.text = "还没有复制记录\n到小贴 App 添加或同步文字，再回到这里刷新。"
            } catch {
                snippets = []
                recordSourceStatus = "共享记录暂不可读，原资料库保持不变。"
                cardEmptyState.text = "暂时无法读取记录\n请打开小贴 App 检查资料库，再回到这里刷新。"
            }
        } else {
            snippets = DemoSnippet.all
            recordSourceStatus = "尚未读取到共享资料库，当前显示演示记录。请先打开小贴 App，再刷新。"
        }
        updateRecordStatus()
        snippetTable.backgroundView = snippets.isEmpty ? cardEmptyState : nil
        snippetTable.reloadData()
    }

    private func chooseCandidate(at index: Int) {
        synchronizeDocumentIdentifier()
        guard visibleCandidates.indices.contains(index) else { return }
        switch visibleCandidates[index].action {
        case .pinyin(let nativeIndex):
            if let committed = engine.selectCandidate(at: nativeIndex), !committed.isEmpty {
                insertHostText(committed)
                chineseContext.appendCommitted(committed)
            }
        case .rawPinyin:
            let raw = engine.commitRaw()
            if !raw.isEmpty {
                insertHostText(raw)
                inputState.replaceWord(with: raw)
                chineseContext.clear()
            }
        case .english(let replacement):
            replaceEnglishWord(with: replacement)
        case .prediction(let text):
            insertHostText(text)
            chineseContext.appendCommitted(text)
        }
        if engine.composition.isEmpty { candidatesExpanded = false }
        updateCompositionPresentation()
    }

    private func insertRawComposition() {
        let raw = engine.commitRaw()
        if !raw.isEmpty { insertHostText(raw) }
    }

    private func commitPendingComposition(preferCandidate: Bool) {
        let text = KeyboardPinyinCommit.takePending(from: engine, preferCandidate: preferCandidate)
        if !text.isEmpty { insertHostText(text); chineseContext.appendCommitted(text) }
        candidatesExpanded = false
    }

    private func deleteBackward() {
        relayReceiver?.invalidatePreparedSession()
        chineseContext.clear()
        if !engine.composition.isEmpty { engine.backspace() }
        else {
            performingOwnTextEdit = true
            ownEdits.recordDeletion(before: cursorContextBefore(), after: cursorContextAfter())
            textDocumentProxy.deleteBackward()
            performingOwnTextEdit = false
            inputState.deleteLiteralCharacter()
        }
        updateCompositionPresentation()
    }

    private func startDeleting() {
        stopDeleting()
        deleteBackward()
        deletionTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(380))
                while !Task.isCancelled {
                    guard let self else { return }
                    self.deleteBackward()
                    try await Task.sleep(for: .milliseconds(75))
                }
            } catch { /* Releasing the key cancels repetition. */ }
        }
    }

    private func stopDeleting() {
        deletionTask?.cancel()
        deletionTask = nil
    }

    @objc private func moveCursor(_ gesture: UILongPressGestureRecognizer) {
        let position = gesture.location(in: view).x
        switch gesture.state {
        case .began:
            relayReceiver?.invalidatePreparedSession()
            inputState.endWord()
            chineseContext.clear()
            ownEdits.reset()
            cursorDragOrigin = position
            cursorDragSteps = 0
            compositionLabel.text = "左右滑动，移动光标"
        case .changed:
            let steps = Int((position - cursorDragOrigin) / 7)
            let delta = steps - cursorDragSteps
            if delta != 0 {
                textDocumentProxy.adjustTextPosition(byCharacterOffset: delta)
                cursorDragSteps = steps
            }
        case .ended, .cancelled, .failed:
            ownEdits.establishCursorBaseline(before: cursorContextBefore(), after: cursorContextAfter())
            updateCompositionPresentation()
        default: break
        }
    }

    private func updateShiftKeys() {
        for (button, value) in letterButtons {
            button.setTitle(shift == .off ? value : value.uppercased(), for: .normal)
        }
        for button in shiftButtons {
            let symbol = shift == .locked ? "capslock.fill" : (shift == .once ? "shift.fill" : "shift")
            button.setImage(UIImage(systemName: symbol), for: .normal)
            button.isSelectedKey = shift != .off
            button.accessibilityValue = shift == .locked ? "已锁定" : (shift == .once ? "下一字母大写" : "小写")
        }
    }

    private func updateReturnKeys() {
        let label: String
        if !engine.composition.isEmpty { label = "拼音" }
        else {
            switch textDocumentProxy.returnKeyType {
            case .go: label = "前往"
            case .google, .yahoo, .search: label = "搜索"
            case .next: label = "下一项"
            case .done: label = "完成"
            case .send: label = "发送"
            case .continue: label = "继续"
            case .join: label = "加入"
            case .route: label = "路线"
            case .emergencyCall: label = "紧急呼叫"
            default: label = "换行"
            }
        }
        for button in returnButtons {
            button.setTitle(label, for: .normal)
            button.accessibilityLabel = engine.composition.isEmpty ? label : "输入当前拼音原文"
        }
        for button in spaceButtons {
            let selectsPinyin = language == .chinese && !engine.composition.isEmpty
            button.setTitle(selectsPinyin ? "空格 / 选词" : (language == .chinese && !isASCIIField ? "空格" : "space"), for: .normal)
            button.accessibilityLabel = selectsPinyin ? "输入第一个拼音候选词" : "输入空格"
        }
    }

    private func updateCompositionPresentation() {
        let hasComposition = !engine.composition.isEmpty
        rebuildCandidates()
        compositionLabel.text = hasComposition ? engine.composition + " ▏" :
            (!inputState.currentWord.isEmpty ? inputState.currentWord :
                (inputState.isLiteralWord ? "English" :
                    (language == .chinese && !isASCIIField ? "中文全拼 · 大写起始可连续输入英文" : "English")))
        compositionLabel.textColor = hasComposition ? .label : .secondaryLabel
        clearButton.isHidden = !hasComposition
        let hasCandidates = !visibleCandidates.isEmpty
        candidatePlaceholder.text = language == .chinese && !inputState.isLiteralWord && !isASCIIField
            ? "输入拼音，点选候选词或按空格" : "英文直接输入 · 候选仅在点选时替换"
        candidatePlaceholder.isHidden = hasCandidates
        candidateList.isHidden = !hasCandidates
        expandButton.isHidden = visibleCandidates.count < 2 || showsCards
        expandButton.setImage(UIImage(systemName: candidatesExpanded ? "chevron.up" : "chevron.down"), for: .normal)
        expandButton.accessibilityLabel = candidatesExpanded ? "收起候选词" : "展开候选词"
        candidateList.reloadData()
        expandedCandidateList.reloadData()
        compositionContainer.isHidden = showsCards
        candidateContainer.isHidden = showsCards
        rows.isHidden = showsCards || candidatesExpanded
        expandedCandidateList.isHidden = showsCards || !candidatesExpanded
        cardsContainer.isHidden = !showsCards
        if showsCards { updateRecordStatus() }
        cardsButton.isSelected = showsCards
        cardsButton.configuration?.title = "记录"
        cardsButton.configuration?.image = UIImage(systemName: showsCards ? "doc.on.clipboard.fill" : "doc.on.clipboard")
        cardsButton.accessibilityValue = showsCards ? "已展开，再点收起" : "点一下展开复制记录"
        updateReturnKeys()
    }

    private var isASCIIField: Bool {
        switch textDocumentProxy.keyboardType {
        case .URL, .emailAddress, .asciiCapable, .asciiCapableNumberPad: true
        default: false
        }
    }

    private func updateRecordStatus() {
        cardStatus.text = recordSourceStatus + (engine.composition.isEmpty ? "" : "\n当前待选拼音会先上屏，再插入记录。")
    }

    private func updateInputTraits() {
        let ascii = isASCIIField
        languageControl.setEnabled(!ascii, forSegmentAt: 0)
        languageControl.selectedSegmentIndex = ascii || language == .english ? 1 : 0
        if observedASCIIField != ascii {
            observedASCIIField = ascii
            if isViewLoaded { rebuildRows() }
        }
    }

    private func insertHostText(_ text: String) {
        guard !text.isEmpty else { return }
        relayReceiver?.invalidatePreparedSession()
        performingOwnTextEdit = true
        ownEdits.recordInsertion(text, before: cursorContextBefore(), after: cursorContextAfter())
        textDocumentProxy.insertText(text)
        performingOwnTextEdit = false
    }

    private func limitedCursorContext(for knownText: String) -> String? {
        guard !knownText.isEmpty else { return nil }
        return textDocumentProxy.documentContextBeforeInput.map { String($0.suffix(min(65, knownText.count + 1))) }
    }

    private func cursorContextBefore() -> String? {
        textDocumentProxy.documentContextBeforeInput.map { String($0.suffix(65)) }
    }

    private func cursorContextAfter() -> String? {
        textDocumentProxy.documentContextAfterInput.map { String($0.prefix(32)) }
    }

    private func handleHostContextChange() {
        guard !performingOwnTextEdit else { return }
        let before = cursorContextBefore()
        let after = cursorContextAfter()
        let match = ownEdits.classify(before: before, after: after)
        let hasSelection = textDocumentProxy.selectedText?.isEmpty == false
        if inputState.observeHostChange(match, contextBefore: before, hasSelection: hasSelection) {
            // A temporary hide resets own-edit acknowledgement history. Its
            // later context callback alone is not proof that the field moved;
            // a commit still compares the prepared document/cursor snapshot.
            if relayIsActive || hasSelection { relayReceiver?.invalidatePreparedSession() }
            engine.clear()
            chineseContext.clear()
            ownEdits.reset()
            if !hasSelection { ownEdits.establishCursorBaseline(before: before, after: after) }
            candidatesExpanded = false
        } else if match == .current {
            chineseContext.verifyCursorSuffix(before, hasSelection: false)
        } else {
            // Retain only our known commits while a late XPC snapshot is in
            // flight, but do not offer a replacement or next-word prediction.
            chineseContext.suspendSuggestions()
        }
        if isViewLoaded { updateCompositionPresentation() }
    }

    private func rebuildCandidates() {
        if !engine.composition.isEmpty {
            visibleCandidates = engine.candidates.map { Candidate(text: $0.text, comment: $0.comment, action: .pinyin($0.index)) }
            let raw = Candidate(text: engine.composition, comment: "原文", action: .rawPinyin)
            visibleCandidates.insert(raw, at: min(1, visibleCandidates.count))
        } else if !inputState.currentWord.isEmpty {
            let word = inputState.currentWord
            visibleCandidates = [Candidate(text: word, comment: "原文", action: .english(word))]
            if inputState.suggestionsAreCurrent {
                visibleCandidates += englishSuggestions.suggestions(for: word).map {
                    Candidate(text: $0, comment: "英文建议", action: .english($0))
                }
            }
        } else if language == .chinese && !isASCIIField && !chineseContext.predictionText.isEmpty {
            visibleCandidates = engine.predictions(afterCommittedText: chineseContext.predictionText).map {
                Candidate(text: $0, comment: "联想", action: .prediction($0))
            }
        } else { visibleCandidates = [] }
    }

    private func replaceEnglishWord(with replacement: String) {
        synchronizeDocumentIdentifier()
        let word = inputState.currentWord
        guard replacement != word else { return }
        let hasSelection = textDocumentProxy.selectedText?.isEmpty == false
        guard KeyboardInputState.canReplace(word: word, contextBefore: limitedCursorContext(for: word),
                                            hasSelection: hasSelection) else {
            if hasSelection { inputState.endWord(); chineseContext.clear() }
            else { inputState.invalidateSuggestions() }
            candidatesExpanded = false
            return
        }
        inputState.endWord()
        chineseContext.clear()
        relayReceiver?.invalidatePreparedSession()
        performingOwnTextEdit = true
        ownEdits.recordReplacement(removing: word.count, inserting: replacement,
                                  before: cursorContextBefore(), after: cursorContextAfter())
        for _ in word { textDocumentProxy.deleteBackward() }
        textDocumentProxy.insertText(replacement)
        performingOwnTextEdit = false
        inputState.replaceWord(with: replacement)
    }
}

extension KeyboardViewController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer.name == "keyboard.cursor" {
            return engine.composition.isEmpty && !showsCards
        }
        return true
    }
}

extension KeyboardViewController: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        visibleCandidates.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: KeyboardCandidateCell.reuseIdentifier, for: indexPath)
        guard let cell = cell as? KeyboardCandidateCell,
              visibleCandidates.indices.contains(indexPath.item) else { return cell }
        let candidate = visibleCandidates[indexPath.item]
        cell.configure(text: candidate.text, comment: candidate.comment, index: indexPath.item)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        chooseCandidate(at: indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        guard visibleCandidates.indices.contains(indexPath.item) else { return CGSize(width: 60, height: 43) }
        if collectionView === expandedCandidateList {
            let columns: CGFloat = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 3 : 4
            return CGSize(width: max(45, (collectionView.bounds.width - (columns - 1) * 3) / columns), height: 48)
        }
        let value = visibleCandidates[indexPath.item]
        let textWidth = (value.text as NSString).size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: .title3)]).width
        let commentWidth = (value.comment as NSString).size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: .caption2)]).width
        return CGSize(width: min(200, max(46, max(textWidth, commentWidth) + 18)), height: 43)
    }
}

extension KeyboardViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { snippets.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: KeyboardSnippetCell.reuseIdentifier, for: indexPath)
        if let cell = cell as? KeyboardSnippetCell, snippets.indices.contains(indexPath.row) {
            cell.configure(snippet: snippets[indexPath.row])
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard snippets.indices.contains(indexPath.row) else { return }
        synchronizeDocumentIdentifier()
        commitPendingComposition(preferCandidate: true)
        inputState.endWord()
        chineseContext.clear()
        insertHostText(snippets[indexPath.row].text)
        showsCards = false
        layout = .letters
        rebuildRows()
        updateCompositionPresentation()
    }
}
