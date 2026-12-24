import Foundation

/// Shared by the real keyboard and the remote input regression executable.
@MainActor
enum KeyboardPinyinCommit {
    static func takePending(from engine: PinyinEngine, preferCandidate: Bool) -> String {
        var output = ""
        var attempts = 0
        while !engine.composition.isEmpty, preferCandidate, !engine.candidates.isEmpty, attempts < 64 {
            let previous = engine.composition
            if let text = engine.selectCandidate(at: 0), !text.isEmpty { output += text }
            attempts += 1
            if engine.composition == previous { break }
        }
        if !engine.composition.isEmpty { output += engine.commitRaw() }
        return output
    }

    static func accept(_ value: String, into engine: PinyinEngine) -> String {
        // Each displayed key is accepted, including keys beyond the native
        // decoder's 39-byte window. A completed window is committed first.
        var committed = ""
        if engine.isAtInputLimit { committed = takePending(from: engine, preferCandidate: true) }
        engine.input(value)
        return committed
    }
}
