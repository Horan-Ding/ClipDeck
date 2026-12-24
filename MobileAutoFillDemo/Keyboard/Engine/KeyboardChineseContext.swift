import Foundation

/// Only text just committed by this keyboard is eligible for next-word lookup.
/// It is never reconstructed from the host document or persisted.
struct KeyboardChineseContext {
    private(set) var text = ""
    private(set) var suggestionsAreCurrent = false
    var predictionText: String { suggestionsAreCurrent ? text : "" }

    mutating func appendCommitted(_ value: String) {
        guard !value.isEmpty, value.unicodeScalars.allSatisfy({ scalar in
            (0x3400...0x4DBF).contains(scalar.value) || (0x4E00...0x9FFF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
        }) else { clear(); return }
        text = String((text + value).suffix(20))
        suggestionsAreCurrent = true
    }

    mutating func clear() { text = ""; suggestionsAreCurrent = false }
    mutating func suspendSuggestions() { suggestionsAreCurrent = false }

    /// The caller may compare a bounded host suffix only to retain or discard
    /// this already-known text. No host text is adopted as prediction history.
    mutating func verifyCursorSuffix(_ suffix: String?, hasSelection: Bool) {
        guard !text.isEmpty else { return }
        if hasSelection || suffix?.hasSuffix(text) != true { clear() }
        else { suggestionsAreCurrent = true }
    }
}
