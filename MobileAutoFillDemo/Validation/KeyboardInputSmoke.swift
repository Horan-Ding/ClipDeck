import Foundation

private enum CheckFailure: Error { case failed(String) }

@MainActor
private final class InputHarness {
    let engine: PinyinEngine
    var state = KeyboardInputState()
    var language: KeyboardInputState.Language = .chinese
    var output = ""
    var ownEdits = KeyboardOwnEditAcknowledgement()
    var chinese = KeyboardChineseContext()

    init(engine: PinyinEngine) {
        self.engine = engine; engine.clear()
        ownEdits.establishCursorBaseline(before: "", after: "")
    }

    func type(_ text: String, forceASCII: Bool = false) {
        for letter in text.map(String.init) {
            switch state.routeLetter(letter, language: language, pendingPinyin: engine.composition, forceASCII: forceASCII) {
            case .pinyin(let value):
                let committed = KeyboardPinyinCommit.accept(value, into: engine)
                if !committed.isEmpty { insert(committed); chinese.appendCommitted(committed) }
            case .literal(let value): engine.clear(); insert(value); chinese.clear()
            }
        }
    }

    func space() {
        if engine.composition.isEmpty { insert(" "); chinese.clear() }
        else {
            let text = KeyboardPinyinCommit.takePending(from: engine, preferCandidate: true)
            insert(text); chinese.appendCommitted(text)
        }
        state.endWord()
    }

    func boundary(_ text: String) {
        insert(KeyboardPinyinCommit.takePending(from: engine, preferCandidate: true))
        insert(text)
        state.endWord()
        chinese.clear()
    }

    func delete() {
        if engine.composition.isEmpty {
            ownEdits.recordDeletion(before: output, after: "")
            if !output.isEmpty { output.removeLast() }
            state.deleteLiteralCharacter()
        } else { engine.backspace() }
        chinese.clear()
    }

    func changeLanguage(_ value: KeyboardInputState.Language) {
        insert(KeyboardPinyinCommit.takePending(from: engine, preferCandidate: false))
        state.endWord(); language = value
        chinese.clear()
    }

    func insertRecord(_ text: String) {
        insert(KeyboardPinyinCommit.takePending(from: engine, preferCandidate: true))
        state.endWord()
        insert(text)
        chinese.clear()
    }

    func insert(_ text: String) {
        guard !text.isEmpty else { return }
        ownEdits.recordInsertion(text, before: output, after: "")
        output += text
    }

    func observe(before: String?, after: String?, hasSelection: Bool = false) {
        let match = ownEdits.classify(before: before, after: after)
        if state.observeHostChange(match, contextBefore: before, hasSelection: hasSelection) {
            engine.clear(); chinese.clear(); ownEdits.reset()
            if !hasSelection { ownEdits.establishCursorBaseline(before: before, after: after) }
        } else if match == .current {
            chinese.verifyCursorSuffix(before, hasSelection: false)
        } else { chinese.suspendSuggestions() }
    }

    func replaceEnglish(with value: String) throws {
        let word = state.currentWord
        guard KeyboardInputState.canReplace(word: word, contextBefore: output, hasSelection: false) else {
            throw CheckFailure.failed("fixture replacement guard")
        }
        ownEdits.recordReplacement(removing: word.count, inserting: value, before: output, after: "")
        output.removeLast(word.count); output += value
        state.replaceWord(with: value); chinese.clear()
    }

    func choosePinyin(at index: Int) {
        if let text = engine.selectCandidate(at: index) {
            insert(text); chinese.appendCommitted(text)
        }
    }
}

@main
struct KeyboardInputSmoke {
    @MainActor
    static func main() throws {
        guard CommandLine.arguments.count == 3 else { throw CheckFailure.failed("arguments") }
        let dictionary = URL(fileURLWithPath: CommandLine.arguments[1])
        let temporary = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let engine = PinyinEngine(dictionaryURL: dictionary,
                                  userDictionaryURL: temporary.appendingPathComponent("keyboard-input-fixture-userdict.dat"))
        var passed: [String] = []
        func check(_ name: String, _ condition: @autoclosure () -> Bool) throws {
            guard condition() else { throw CheckFailure.failed(name) }
            passed.append(name)
        }
        try check("real-decoder-available", engine.available)

        for word in ["Hello", "iPhone", "aBook", "myApp", "helloWorld", "APIClient", "HTTPServer", "Xcode", "aB"] {
            let input = InputHarness(engine: engine)
            input.type(word)
            try check("chinese-mode-literal-" + word, input.output == word && engine.composition.isEmpty)
        }

        do {
            let input = InputHarness(engine: engine)
            input.type("Hello"); input.space(); input.type("nihao"); input.space()
            try check("space-returns-to-pinyin", input.output == "Hello 你好")
            input.type("Xcode"); input.boundary(","); input.type("zhongwen"); input.space()
            try check("punctuation-returns-to-pinyin", input.output == "Hello 你好Xcode,中文")
        }
        do {
            let input = InputHarness(engine: engine)
            input.changeLanguage(.english); input.type("nihao"); input.space(); input.type("Hello")
            try check("explicit-english-never-decodes", input.output == "nihao Hello" && engine.composition.isEmpty)
        }
        do {
            let input = InputHarness(engine: engine)
            input.type("i"); input.changeLanguage(.english); input.type("Phone")
            try check("language-change-preserves-raw-prefix", input.output == "iPhone")
        }
        do {
            let input = InputHarness(engine: engine)
            input.type("Hello"); input.delete(); input.delete(); input.type("lo")
            try check("backspace-keeps-literal-word", input.output == "Hello")
            for _ in 0..<5 { input.delete() }
            input.type("nihao"); input.space()
            try check("deleting-whole-word-resets-routing", input.output == "你好")
        }
        do {
            let input = InputHarness(engine: engine)
            let text = "A" + String(repeating: "b", count: 99)
            input.type(text)
            try check("long-ascii-word-never-drops-keys", input.output == text && input.state.literalLength == 100)
            try check("long-ascii-word-bounds-suggestion-memory", input.state.currentWord.isEmpty)
            for _ in 0..<100 { input.delete() }
            try check("long-ascii-word-delete-fully-resets", !input.state.isLiteralWord && input.output.isEmpty)
        }
        do {
            let input = InputHarness(engine: engine)
            let raw = String(repeating: "v", count: 92)
            input.type(raw)
            input.output += KeyboardPinyinCommit.takePending(from: engine, preferCandidate: false)
            try check("native-39-byte-window-continues-without-loss", input.output == raw)
        }
        do {
            let input = InputHarness(engine: engine)
            input.type("nihao"); input.insertRecord("[XT-RECORD]")
            try check("record-insertion-keeps-pending-chinese", input.output == "你好[XT-RECORD]")
            input.type("Hello"); input.insertRecord("[XT-SECOND]"); input.type("zhongwen"); input.space()
            try check("record-insertion-keeps-english-and-resets-word", input.output == "你好[XT-RECORD]Hello[XT-SECOND]中文")
        }
        do {
            let input = InputHarness(engine: engine)
            input.type("hello", forceASCII: true)
            try check("ascii-field-bypasses-pinyin", input.output == "hello" && engine.composition.isEmpty)
        }
        do {
            var state = KeyboardInputState()
            let first = UUID(), second = UUID()
            try check("initial-field-is-not-transition", !state.synchronizeDocument(first))
            _ = state.routeLetter("H", language: .chinese, pendingPinyin: "")
            try check("new-field-clears-word", state.synchronizeDocument(second) && !state.isLiteralWord)
            try check("new-field-lowercase-goes-to-pinyin", state.routeLetter("n", language: .chinese, pendingPinyin: "") == .pinyin("n"))
            _ = state.routeLetter("H", language: .chinese, pendingPinyin: "n")
            _ = state.observeHostChange(.external, contextBefore: "somewhere else", hasSelection: false)
            try check("definite-cursor-movement-clears-tracked-word", !state.isLiteralWord && state.currentWord.isEmpty)
            _ = state.routeLetter("H", language: .chinese, pendingPinyin: "")
            state.selectionDidChange(contextBefore: nil, hasSelection: false)
            try check("unavailable-context-disables-replacements-not-latin-routing", state.isLiteralWord && !state.suggestionsAreCurrent)
            try check("unavailable-context-next-letter-stays-latin", state.routeLetter("e", language: .chinese, pendingPinyin: "") == .literal("e"))
        }

        do {
            let input = InputHarness(engine: engine)
            input.type("H"); input.type("e")
            input.observe(before: "H", after: "")
            try check("late-H-ack-keeps-latin-mode", input.state.isLiteralWord && !input.state.suggestionsAreCurrent)
            input.type("l")
            try check("H-e-late-H-l-does-not-enter-pinyin", input.output == "Hel" && engine.composition.isEmpty)
            input.observe(before: "Hel", after: "")
            try check("current-ack-restores-safe-english-suggestions", input.state.suggestionsAreCurrent)
            input.observe(before: "He", after: "")
            input.type("lo")
            try check("older-ack-after-current-ack-still-preserves-word", input.output == "Hello" && engine.composition.isEmpty)
            input.observe(before: "He", after: "llo")
            try check("real-cursor-move-clears-latin-mode", !input.state.isLiteralWord)
        }
        do {
            let input = InputHarness(engine: engine)
            input.type("Hello"); input.delete()
            input.observe(before: "Hello", after: "")
            input.type("o")
            try check("late-pre-delete-ack-keeps-latin-mode", input.output == "Hello" && engine.composition.isEmpty)
            try input.replaceEnglish(with: "HelloWorld")
            input.observe(before: "H", after: "")
            input.type("s")
            try check("replacement-intermediate-ack-does-not-reset-latin", input.output == "HelloWorlds" && engine.composition.isEmpty)
        }
        do {
            let input = InputHarness(engine: engine)
            input.type("A" + String(repeating: "b", count: 99))
            input.observe(before: nil, after: nil, hasSelection: true)
            try check("explicit-selection-clears-overflowed-latin-state", !input.state.isLiteralWord)
        }
        do {
            let input = InputHarness(engine: engine)
            input.type("nihao")
            input.observe(before: "", after: "")
            try check("unchanged-cursor-baseline-keeps-uncommitted-pinyin", engine.composition == "nihao")
            input.observe(before: "", after: "文字")
            try check("definite-external-position-cancels-uncommitted-pinyin", engine.composition.isEmpty)
        }
        do {
            let input = InputHarness(engine: engine)
            input.type("nihaozhongguo")
            guard let index = engine.candidates.firstIndex(where: { $0.text == "你好" }) else {
                throw CheckFailure.failed("partial-pinyin-fixture-candidate")
            }
            input.choosePinyin(at: index)
            try check("partial-pinyin-fixture-retains-remainder", engine.composition == "zhongguo")
            input.observe(before: "", after: "")
            try check("late-own-partial-commit-ack-keeps-remainder", engine.composition == "zhongguo")
            input.observe(before: "你好", after: "")
            try check("current-own-partial-commit-ack-keeps-remainder", engine.composition == "zhongguo")
            input.observe(before: "", after: "你好")
            try check("external-cursor-move-cancels-pending-pinyin", engine.composition.isEmpty)
        }
        do {
            let input = InputHarness(engine: engine)
            input.type("nihao"); input.space(); input.type("zhongguo"); input.space()
            input.observe(before: "你好", after: "")
            try check("late-own-chinese-ack-retains-known-commits", input.chinese.text == "你好中国" && input.chinese.predictionText.isEmpty)
            input.observe(before: "你好中国", after: "")
            try check("current-chinese-ack-restores-own-predictions", input.chinese.predictionText == "你好中国")
        }

        try check("replacement-matches-whole-current-word", KeyboardInputState.canReplace(word: "helo", contextBefore: "say helo", hasSelection: false))
        try check("replacement-rejects-larger-word-suffix", !KeyboardInputState.canReplace(word: "helo", contextBefore: "prefixhelo", hasSelection: false))
        try check("replacement-rejects-cursor-movement", !KeyboardInputState.canReplace(word: "helo", contextBefore: "say he", hasSelection: false))
        try check("replacement-rejects-selection", !KeyboardInputState.canReplace(word: "helo", contextBefore: "helo", hasSelection: true))
        try check("replacement-rejects-unavailable-context", !KeyboardInputState.canReplace(word: "helo", contextBefore: nil, hasSelection: false))
        try check("replacement-rejects-url-tail", !KeyboardInputState.canReplace(word: "helo", contextBefore: "https://helo", hasSelection: false))
        try check("replacement-rejects-email-tail", !KeyboardInputState.canReplace(word: "helo", contextBefore: "me@helo", hasSelection: false))
        try check("replacement-preserves-adjacent-emoji", KeyboardInputState.canReplace(word: "helo", contextBefore: "👩🏽‍💻helo", hasSelection: false))
        try check("identifier-not-offered-spelling-correction", KeyboardInputState.hasMixedCapitalization("APIClient") && KeyboardInputState.hasMixedCapitalization("iPhone"))
        try check("ordinary-capitalized-word-can-have-suggestions", !KeyboardInputState.hasMixedCapitalization("Hello"))

        do {
            var history = KeyboardChineseContext()
            history.appendCommitted("你好")
            history.verifyCursorSuffix("原来你好", hasSelection: false)
            try check("own-chinese-context-kept-after-own-insert", history.text == "你好")
            history.verifyCursorSuffix("另一位置", hasSelection: false)
            try check("host-chinese-never-adopted-into-prediction-history", history.text.isEmpty)
            history.appendCommitted(String(repeating: "你", count: 30))
            try check("chinese-history-capped-at-twenty", history.text.count == 20)
            history.verifyCursorSuffix(nil, hasSelection: false)
            try check("unavailable-chinese-context-clears-predictions", history.text.isEmpty)
            history.appendCommitted("你好"); history.appendCommitted("Hello")
            try check("latin-output-breaks-chinese-prediction-context", history.text.isEmpty)
        }
        let report: [String: Any] = ["passed": true, "checksPassed": passed.count,
                                     "checks": passed, "realNativePinyinDecoderUsed": true,
                                     "personalInputRead": false, "networkOperations": false,
                                     "phoneUIValidated": false]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }
}
