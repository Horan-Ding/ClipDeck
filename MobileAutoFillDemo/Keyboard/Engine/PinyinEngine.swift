import Foundation

struct PinyinCandidate: Identifiable, Hashable {
    let index: Int
    let text: String
    let comment: String
    var id: Int { index }
}

/// Offline Android/AOSP sentence decoder. Only explicit key taps are supplied;
/// this service never reads a host field or writes text to the system clipboard.
@MainActor
final class PinyinEngine {
    private static var decoderReady = false
    private(set) var composition = ""
    private(set) var candidates: [PinyinCandidate] = []
    private(set) var available = false
    private let maxInputLength = 39
    var isAtInputLimit: Bool { composition.utf8.count >= maxInputLength }

    init(dictionaryURL overrideDictionary: URL? = nil, userDictionaryURL overrideUserDictionary: URL? = nil) {
        if Self.decoderReady, overrideDictionary == nil, overrideUserDictionary == nil {
            available = true
            xt_pinyin_reset()
            return
        }
        let bundledDictionary = Bundle.main.url(forResource: "dict_pinyin", withExtension: "dat", subdirectory: "Pinyin")
        guard let dictionary = overrideDictionary ?? bundledDictionary,
              FileManager.default.fileExists(atPath: dictionary.path) else { return }
        let directory = overrideUserDictionary?.deletingLastPathComponent() ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("PinyinLocal", isDirectory: true)
        guard let directory else { return }
        do {
            #if os(iOS)
            let attributes: [FileAttributeKey: Any]? = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            #else
            let attributes: [FileAttributeKey: Any]? = nil
            #endif
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: attributes)
            var localDirectory = directory
            var excluded = URLResourceValues()
            excluded.isExcludedFromBackup = true
            try localDirectory.setResourceValues(excluded)
            let userDictionary = overrideUserDictionary ?? directory.appendingPathComponent("userdict.dat")
            available = dictionary.path.withCString { systemPath in
                userDictionary.path.withCString { userPath in xt_pinyin_open(systemPath, userPath) }
            }
            Self.decoderReady = available
        } catch {
            available = false
        }
    }

    func input(_ letter: String) {
        for character in letter.lowercased() {
            guard character == "'" || (character.isASCII && character >= "a" && character <= "z"),
                  composition.utf8.count < maxInputLength else { continue }
            composition.append(character)
        }
        refresh()
    }

    func backspace() {
        guard !composition.isEmpty else { return }
        composition.removeLast()
        refresh()
    }

    func clear() {
        composition = ""
        candidates = []
        if available { xt_pinyin_reset() }
    }

    /// Commits only the selected Hanzi prefix. Remaining pinyin is immediately
    /// decoded again and remains visible for subsequent candidate selection.
    func selectCandidate(at index: Int) -> String? {
        guard available, candidates.indices.contains(index),
              candidates[index].index == index else { return nil }
        let raw = composition
        guard xt_pinyin_choose(index) > 0 else { return nil }
        let fixedLength = Int(xt_pinyin_fixed_length())
        let consumed = Int(xt_pinyin_consumed_spelling())
        let sentence = candidateText(at: 0)
        guard fixedLength > 0, consumed > 0, consumed <= raw.utf8.count else {
            refresh()
            return nil
        }
        let committed = String(sentence.prefix(fixedLength))
        guard !committed.isEmpty else {
            refresh()
            return nil
        }
        composition = String(raw.dropFirst(consumed))
        while composition.first == "'" { composition.removeFirst() }
        xt_pinyin_flush()
        refresh()
        return committed
    }

    func commitRaw() -> String {
        let text = composition
        clear()
        return text
    }

    /// Returns only text to append after a confirmed Hanzi commit. The caller
    /// supplies its own in-memory commits; this never reads a host document.
    /// An active spelling remains untouched. Native history is capped at seven
    /// BMP Hanzi; malformed, mixed-script and excessive input is rejected.
    func predictions(afterCommittedText text: String, limit: Int = 12) -> [String] {
        guard available, composition.isEmpty, limit > 0 else { return [] }
        let scalars = text.unicodeScalars.prefix(65)
        guard !scalars.isEmpty, scalars.count <= 64,
              scalars.allSatisfy(Self.isBMPHanzi) else { return [] }
        let history = scalars.suffix(7).map { UInt16($0.value) }
        let width = Int(xt_pinyin_prediction_width())
        guard (2...32).contains(width) else { return [] }
        let requested = min(limit, 20)
        var buffer = [UInt16](repeating: 0, count: width * requested)
        let count = buffer.withUnsafeMutableBufferPointer { output in
            history.withUnsafeBufferPointer { input in
                Int(xt_pinyin_predict(input.baseAddress, input.count,
                                     output.baseAddress, output.count, requested))
            }
        }
        guard (0...requested).contains(count) else { return [] }
        var seen: Set<String> = []
        var values: [String] = []
        for index in 0..<count {
            let start = index * width
            let row = buffer[start..<(start + width)]
            let value = String(decoding: row.prefix(while: { $0 != 0 }), as: UTF16.self)
            if !value.isEmpty, value.unicodeScalars.allSatisfy(Self.isBMPHanzi),
               seen.insert(value).inserted {
                values.append(value)
            }
        }
        return values
    }

    private static func isBMPHanzi(_ scalar: Unicode.Scalar) -> Bool {
        (0x3400...0x4DBF).contains(scalar.value) || (0x4E00...0x9FFF).contains(scalar.value)
    }

    private func refresh() {
        candidates = []
        guard available else { return }
        xt_pinyin_reset()
        guard !composition.isEmpty else { return }
        let count = composition.withCString { xt_pinyin_search($0, composition.utf8.count) }
        for index in 0..<min(Int(count), 60) {
            let text = candidateText(at: index)
            // Keep offsets contiguous so the view's offset matches the decoder.
            guard !text.isEmpty else { break }
            candidates.append(PinyinCandidate(index: index, text: text, comment: index == 0 ? "首选" : ""))
        }
    }

    private func candidateText(at index: Int) -> String {
        var buffer = [UInt16](repeating: 0, count: 128)
        let length = buffer.withUnsafeMutableBufferPointer {
            Int(xt_pinyin_candidate(index, $0.baseAddress, $0.count))
        }
        guard length > 0 else { return "" }
        return String(decoding: buffer.prefix(length), as: UTF16.self)
    }
}
