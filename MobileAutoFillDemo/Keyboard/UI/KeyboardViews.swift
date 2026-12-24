import UIKit

@MainActor
final class KeyboardKeyButton: UIButton {
    var accessibilityAction: (() -> Void)?
    var isUtilityKey = false { didSet { updateAppearance() } }
    var isSelectedKey = false { didSet { updateAppearance() } }
    var showsKeyPreview = false
    private let keyPreview = UILabel()

    override var isHighlighted: Bool {
        didSet { updateAppearance(); updateKeyPreview() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = 6
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.12
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0
        titleLabel?.font = UIFont.preferredFont(forTextStyle: .title3)
        titleLabel?.adjustsFontForContentSizeCategory = true
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.65
        setTitleColor(.label, for: .normal)
        accessibilityTraits = [.button, .keyboardKey]
        keyPreview.isUserInteractionEnabled = false
        keyPreview.isAccessibilityElement = false
        keyPreview.textAlignment = .center
        keyPreview.font = .systemFont(ofSize: 30, weight: .regular)
        keyPreview.backgroundColor = .secondarySystemGroupedBackground
        keyPreview.textColor = .label
        keyPreview.layer.cornerRadius = 10
        keyPreview.layer.masksToBounds = false
        keyPreview.layer.shadowColor = UIColor.black.cgColor
        keyPreview.layer.shadowOpacity = 0.18
        keyPreview.layer.shadowOffset = CGSize(width: 0, height: 1)
        keyPreview.layer.shadowRadius = 4
        keyPreview.isHidden = true
        addSubview(keyPreview)
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func accessibilityActivate() -> Bool {
        guard let accessibilityAction else { return super.accessibilityActivate() }
        accessibilityAction()
        return true
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // Include half of the visual inter-key gap in the touch target.
        bounds.insetBy(dx: -2.5, dy: -3).contains(point)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        keyPreview.frame = CGRect(x: (bounds.width - 54) / 2, y: -57, width: 54, height: 54)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { keyPreview.isHidden = true }
    }

    private func updateKeyPreview() {
        let visible = isHighlighted && showsKeyPreview && !isUtilityKey
        keyPreview.text = title(for: .normal)
        keyPreview.isHidden = !visible
        layer.zPosition = visible ? 10 : 0
    }

    private func updateAppearance() {
        if isSelectedKey {
            backgroundColor = isHighlighted ? .systemGray3 : .systemTeal
            setTitleColor(.white, for: .normal)
            tintColor = .white
        } else {
            backgroundColor = isHighlighted ? .systemGray3 :
                (isUtilityKey ? .tertiarySystemFill : .secondarySystemGroupedBackground)
            setTitleColor(.label, for: .normal)
            tintColor = .label
        }
    }
}

@MainActor
final class KeyboardCandidateCell: UICollectionViewCell {
    static let reuseIdentifier = "KeyboardCandidateCell"
    private let wordLabel = UILabel()
    private let commentLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let labels = UIStackView(arrangedSubviews: [wordLabel, commentLabel])
        labels.axis = .vertical
        labels.alignment = .center
        labels.spacing = 0
        labels.translatesAutoresizingMaskIntoConstraints = false
        wordLabel.font = UIFont.preferredFont(forTextStyle: .title3)
        wordLabel.adjustsFontForContentSizeCategory = true
        wordLabel.adjustsFontSizeToFitWidth = true
        wordLabel.minimumScaleFactor = 0.7
        wordLabel.textColor = .label
        commentLabel.font = UIFont.preferredFont(forTextStyle: .caption2)
        commentLabel.adjustsFontForContentSizeCategory = true
        commentLabel.textColor = .secondaryLabel
        contentView.addSubview(labels)
        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            labels.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            labels.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            labels.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 2),
            labels.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -2)
        ])
        contentView.layer.cornerRadius = 8
        isAccessibilityElement = true
        accessibilityTraits = [.button]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet { contentView.backgroundColor = isHighlighted ? .tertiarySystemFill : .clear }
    }

    func configure(text: String, comment: String, index: Int) {
        wordLabel.text = text
        commentLabel.text = comment
        commentLabel.isHidden = comment.isEmpty
        wordLabel.textColor = index == 0 ? .systemTeal : .label
        accessibilityLabel = text
        accessibilityHint = comment.isEmpty ? "点按输入" : "\(comment)，点按输入"
        accessibilityIdentifier = "keyboard.candidate.\(index)"
    }
}

@MainActor
final class KeyboardSnippetCell: UITableViewCell {
    static let reuseIdentifier = "KeyboardSnippetCell"
    private let title = UILabel()
    private let preview = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        let labels = UIStackView(arrangedSubviews: [title, preview])
        labels.axis = .vertical
        labels.spacing = 5
        labels.translatesAutoresizingMaskIntoConstraints = false
        title.font = UIFont.preferredFont(forTextStyle: .caption1)
        title.textColor = .secondaryLabel
        title.adjustsFontForContentSizeCategory = true
        preview.font = UIFont.preferredFont(forTextStyle: .body)
        preview.textColor = .label
        preview.numberOfLines = 2
        preview.adjustsFontForContentSizeCategory = true
        contentView.addSubview(labels)
        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            labels.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            labels.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            labels.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10)
        ])
        accessoryType = .none
        accessibilityTraits = [.button]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(snippet: DemoSnippet) {
        title.text = snippet.title
        preview.text = snippet.text
        accessibilityLabel = "\(snippet.title)，\(snippet.text)"
        accessibilityHint = "点按直接输入，然后返回字母键盘"
        accessibilityIdentifier = "keyboard.snippet.\(snippet.id)"
    }
}
