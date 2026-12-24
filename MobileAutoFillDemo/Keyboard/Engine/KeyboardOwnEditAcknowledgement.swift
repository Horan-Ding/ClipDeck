import Foundation

/// Separates delayed notifications for this keyboard's edits from an observed
/// move to a different cursor position. It retains only bounded own-output
/// suffixes and ephemeral fingerprints of bounded cursor context, never host
/// text, document contents, prediction history, files or network data.
struct KeyboardOwnEditAcknowledgement {
    enum Match: Equatable { case current, stale, ambiguous, unavailable, external }
    private struct Stamp {
        let beforeFingerprint: Int
        let ownSuffix: String
        let afterFingerprint: Int
    }
    private var stamps: [Stamp] = []
    private var ownSuffix = ""
    private let contextLimit = 65
    private let suffixLimit = 20

    mutating func reset() { stamps = []; ownSuffix = "" }

    mutating func establishCursorBaseline(before: String?, after: String?) {
        reset()
        remember(before: before ?? "", after: after)
    }

    mutating func recordInsertion(_ text: String, before: String?, after: String?) {
        guard !text.isEmpty else { return }
        remember(before: before ?? "", after: after)
        ownSuffix = String((ownSuffix + text).suffix(contextLimit))
        remember(before: String(((before ?? "") + text).suffix(contextLimit)), after: after)
    }

    mutating func recordDeletion(_ count: Int = 1, before: String?, after: String?) {
        remember(before: before ?? "", after: after)
        ownSuffix = String(ownSuffix.dropLast(min(max(0, count), ownSuffix.count)))
        remember(before: String((before ?? "").dropLast(max(0, count))), after: after)
    }

    mutating func recordReplacement(removing count: Int, inserting text: String, before: String?, after: String?) {
        var intermediate = before
        for _ in 0..<max(0, count) {
            recordDeletion(before: intermediate, after: after)
            intermediate = intermediate.map { String($0.dropLast()) }
        }
        recordInsertion(text, before: intermediate, after: after)
    }

    func classify(before: String?, after: String?) -> Match {
        guard before != nil || after != nil else { return .unavailable }
        let beforeTail = String((before ?? "").suffix(contextLimit))
        let afterFingerprint = String((after ?? "").prefix(32)).hashValue
        guard let latest = stamps.last else { return .external }
        func matches(_ stamp: Stamp) -> Bool {
            stamp.afterFingerprint == afterFingerprint &&
                (stamp.beforeFingerprint == beforeTail.hashValue ||
                 (!stamp.ownSuffix.isEmpty && beforeTail.hasSuffix(stamp.ownSuffix)))
        }
        if matches(latest) { return .current }
        if stamps.dropLast().contains(where: matches) { return .stale }
        // An unchanged suffix after the cursor can be an older XPC snapshot.
        // It must not turn a just-typed Latin word back into pinyin.
        return latest.afterFingerprint == afterFingerprint ? .ambiguous : .external
    }

    private mutating func remember(before: String, after: String?) {
        stamps.append(Stamp(beforeFingerprint: String(before.suffix(contextLimit)).hashValue,
                            ownSuffix: String(ownSuffix.suffix(suffixLimit)),
                            afterFingerprint: String((after ?? "").prefix(32)).hashValue))
        if stamps.count > 24 { stamps.removeFirst(stamps.count - 24) }
    }
}
