import Foundation

/// Tracks only characters produced by this keyboard in the current field.
/// A capital letter promotes an unconfirmed Latin spelling to a literal word;
/// the rest of that word must never fall back into the pinyin decoder.
struct KeyboardInputState {
    enum Language: Equatable { case chinese, english }
    enum LetterRoute: Equatable {
        case pinyin(String)
        /// Includes any unconfirmed pinyin prefix that must remain Latin text.
        case literal(String)
    }

    private(set) var isLiteralWord = false
    private(set) var literalLength = 0
    private(set) var currentWord = ""
    private(set) var suggestionsAreCurrent = false
    private var documentIdentifier: UUID?
    private var tracksWholeWord = true
    private static let maximumTrackedCharacters = 64

    @discardableResult
    mutating func synchronizeDocument(_ identifier: UUID) -> Bool {
        let changed = documentIdentifier != nil && documentIdentifier != identifier
        documentIdentifier = identifier
        if changed { endWord() }
        return changed
    }

    mutating func selectionDidChange(contextBefore: String?, hasSelection: Bool) {
        if hasSelection { endWord(); return }
        guard !currentWord.isEmpty else { return }
        suggestionsAreCurrent = contextBefore?.hasSuffix(currentWord) == true
    }

    /// Returns true only for a definite external cursor/selection change.
    /// Ambiguous and stale own acknowledgements may suppress suggestions but
    /// must not silently route the next lowercase letter to the Hanzi engine.
    mutating func observeHostChange(_ match: KeyboardOwnEditAcknowledgement.Match,
                                   contextBefore: String?, hasSelection: Bool) -> Bool {
        if hasSelection { endWord(); return true }
        switch match {
        case .external: endWord(); return true
        case .current: selectionDidChange(contextBefore: contextBefore, hasSelection: false)
        case .stale, .ambiguous, .unavailable: invalidateSuggestions()
        }
        return false
    }

    mutating func routeLetter(_ letter: String, language: Language,
                              pendingPinyin: String, forceASCII: Bool = false) -> LetterRoute {
        let hasUppercase = letter.utf8.contains { (65...90).contains($0) }
        if language == .english || forceASCII || isLiteralWord || hasUppercase {
            let prefix = isLiteralWord ? "" : pendingPinyin
            let text = prefix + letter
            appendLiteral(text)
            return .literal(text)
        }
        return .pinyin(letter.lowercased())
    }

    /// Numbers and word joiners can continue a word such as APIClient2 or my_app.
    /// Ordinary punctuation, spaces and explicit input-mode changes end it.
    mutating func appendLiteral(_ text: String) {
        guard !text.isEmpty else { return }
        isLiteralWord = true
        literalLength += text.count
        if tracksWholeWord && currentWord.count + text.count <= Self.maximumTrackedCharacters {
            currentWord += text
        } else {
            currentWord = ""
            tracksWholeWord = false
        }
        suggestionsAreCurrent = tracksWholeWord && !currentWord.isEmpty
    }

    mutating func deleteLiteralCharacter() {
        guard isLiteralWord else { return }
        literalLength = max(0, literalLength - 1)
        if tracksWholeWord && !currentWord.isEmpty { currentWord.removeLast() }
        suggestionsAreCurrent = tracksWholeWord && !currentWord.isEmpty
        if literalLength == 0 { endWord() }
    }

    mutating func replaceWord(with text: String) {
        endWord()
        appendLiteral(text)
    }

    mutating func endWord() {
        isLiteralWord = false
        literalLength = 0
        currentWord = ""
        tracksWholeWord = true
        suggestionsAreCurrent = false
    }

    /// When the OS cannot expose context, retain input routing but stop offering
    /// replacements. No unknown host characters are treated as our own word.
    mutating func invalidateSuggestions() {
        suggestionsAreCurrent = false
    }

    static func isWordContinuation(_ value: String) -> Bool {
        value.utf8.allSatisfy { byte in
            (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
                || byte == 39 || byte == 45 || byte == 95
        } && !value.isEmpty
    }

    /// A replacement must cover exactly the current word immediately before
    /// the cursor, not an arbitrary matching suffix in a larger word/URL.
    static func canReplace(word: String, contextBefore: String?, hasSelection: Bool) -> Bool {
        guard !hasSelection, !word.isEmpty, word.count <= maximumTrackedCharacters,
              let contextBefore, contextBefore.hasSuffix(word) else { return false }
        let prefix = contextBefore.dropLast(word.count)
        if let previous = prefix.last {
            let value = String(previous)
            if isWordContinuation(value) || ["@", ".", "/", "\\", ":"].contains(value) { return false }
        }
        return true
    }

    static func hasMixedCapitalization(_ word: String) -> Bool {
        guard word.count > 1 else { return false }
        let tail = word.dropFirst()
        return tail.contains { $0.isUppercase } && word != word.uppercased()
    }
}
