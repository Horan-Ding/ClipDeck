import UIKit

/// Uses the OS's installed English dictionary for this keyboard's in-memory
/// word only. No host paragraph, learned word, file, or network service is used.
@MainActor
final class EnglishSuggestions {
    private let checker = UITextChecker()
    private let language = UITextChecker.availableLanguages.first(where: { $0 == "en_US" })
        ?? UITextChecker.availableLanguages.first(where: { $0.hasPrefix("en") })

    func suggestions(for word: String) -> [String] {
        guard let language, (2...40).contains(word.count),
              word.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || $0 == 39 }),
              !KeyboardInputState.hasMixedCapitalization(word) else { return [] }
        let range = NSRange(location: 0, length: word.utf16.count)
        let spelling = checker.rangeOfMisspelledWord(in: word, range: range,
                                                    startingAt: 0, wrap: false, language: language)
        let guesses = spelling.location == NSNotFound ? [] : checker.guesses(forWordRange: range, in: word, language: language) ?? []
        let completions = checker.completions(forPartialWordRange: range, in: word, language: language) ?? []
        var values: [String] = []
        for candidate in guesses + completions {
            guard !candidate.isEmpty, candidate.count <= 64,
                  candidate.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || $0 == 39 || $0 == 45 }) else { continue }
            let adjusted: String
            if word == word.uppercased() { adjusted = candidate.uppercased() }
            else if word.first?.isUppercase == true { adjusted = candidate.prefix(1).uppercased() + candidate.dropFirst() }
            else { adjusted = candidate.lowercased() }
            if adjusted.caseInsensitiveCompare(word) != .orderedSame && !values.contains(adjusted) {
                values.append(adjusted)
                if values.count == 5 { break }
            }
        }
        return values
    }
}
