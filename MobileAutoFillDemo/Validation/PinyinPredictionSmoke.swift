import Foundation

@main
struct PinyinPredictionSmoke {
    @MainActor static func main() throws {
        let dictionary = URL(fileURLWithPath: CommandLine.arguments[1])
        let temporary = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let engine = PinyinEngine(dictionaryURL: dictionary,
                                  userDictionaryURL: temporary.appendingPathComponent("prediction-user.dat"))
        precondition(engine.available)
        var cases: [[String: Any]] = []

        var examples: [String: [String]] = [:]
        for history in ["中", "中国", "你好", "今天", "我爱", "今天天气", "输入法"] {
            let values = engine.predictions(afterCommittedText: history)
            precondition(values.count <= 12 && Set(values).count == values.count)
            precondition(values.allSatisfy { !$0.isEmpty })
            examples[history] = values
        }
        // DictList::predict copies the suffix after the history into its output.
        precondition(engine.predictions(afterCommittedText: "中", limit: 20).contains("国"),
                     "The native dictionary must provide the continuation 国 for 中")
        precondition(examples.values.contains { !$0.isEmpty })
        cases.append(["fixture": "real-native-continuations", "examples": examples, "passed": true])

        for invalid in ["", "hello", "你好hello", "你好🌿", "🌿", "𠀀", "你好。", " ", "\0"] {
            precondition(engine.predictions(afterCommittedText: invalid).isEmpty)
        }
        cases.append(["fixture": "empty-mixed-emoji-and-control-rejected", "passed": true])

        precondition(engine.predictions(afterCommittedText: String(repeating: "中国", count: 10_000)).isEmpty)
        let longAllowed = String(repeating: "今天中国", count: 16)
        let shortHistory = String(longAllowed.suffix(7))
        precondition(engine.predictions(afterCommittedText: longAllowed) ==
                     engine.predictions(afterCommittedText: shortHistory))
        cases.append(["fixture": "bounded-history-and-native-seven-character-window", "passed": true])

        precondition(engine.predictions(afterCommittedText: "中国", limit: 0).isEmpty)
        precondition(engine.predictions(afterCommittedText: "中国", limit: Int.min).isEmpty)
        precondition(engine.predictions(afterCommittedText: "中国", limit: 1).count <= 1)
        precondition(engine.predictions(afterCommittedText: "中国", limit: Int.max).count <= 20)
        cases.append(["fixture": "zero-negative-and-oversized-limit", "passed": true])

        engine.input("nihaozhongguo")
        let previousComposition = engine.composition
        let previousCandidates = engine.candidates
        precondition(engine.predictions(afterCommittedText: "中国").isEmpty)
        precondition(engine.composition == previousComposition && engine.candidates == previousCandidates)
        let partial = engine.candidates.firstIndex { $0.text == "你好" }!
        precondition(engine.selectCandidate(at: partial) == "你好")
        precondition(engine.composition == "zhongguo")
        let remainingCandidates = engine.candidates
        precondition(engine.predictions(afterCommittedText: "你好").isEmpty)
        precondition(engine.composition == "zhongguo" && engine.candidates == remainingCandidates)
        let country = engine.candidates.firstIndex { $0.text == "中国" }!
        precondition(engine.selectCandidate(at: country) == "中国")
        precondition(engine.composition.isEmpty)
        precondition(!engine.predictions(afterCommittedText: "中国").isEmpty)
        cases.append(["fixture": "active-and-partial-composition-preserved", "passed": true])

        let copied = engine.predictions(afterCommittedText: "今天")
        let retained = copied
        _ = engine.predictions(afterCommittedText: "中国")
        engine.input("nihao")
        precondition(engine.candidates.contains { $0.text == "你好" })
        engine.clear()
        precondition(copied == retained)
        cases.append(["fixture": "returned-strings-independent-and-next-search-intact", "passed": true])

        let width = Int(xt_pinyin_prediction_width())
        precondition(width == 8)
        let history: [UInt16] = Array("中国".utf16)
        var guarded = [UInt16](repeating: 0xCAFE, count: width * 2 + 2)
        let returned = guarded.withUnsafeMutableBufferPointer { output in
            history.withUnsafeBufferPointer { input in
                Int(xt_pinyin_predict(input.baseAddress, input.count,
                                     output.baseAddress! + 1, width * 2, Int.max))
            }
        }
        precondition((0...2).contains(returned))
        precondition(guarded.first == 0xCAFE && guarded.last == 0xCAFE)
        for index in 0..<returned { precondition(guarded[1 + index * width + width - 1] == 0) }
        var tooSmall = [UInt16](repeating: 0xCAFE, count: width - 1)
        let rejected = tooSmall.withUnsafeMutableBufferPointer { output in
            history.withUnsafeBufferPointer { input in
                xt_pinyin_predict(input.baseAddress, input.count,
                                 output.baseAddress, output.count, 20)
            }
        }
        precondition(rejected == 0 && tooSmall.allSatisfy { $0 == 0xCAFE })
        cases.append(["fixture": "bridge-capacity-and-sentinels", "passed": true])

        engine.input("zzzz")
        var blockedBuffer = [UInt16](repeating: 0xCAFE, count: width)
        let blocked = blockedBuffer.withUnsafeMutableBufferPointer { output in
            history.withUnsafeBufferPointer { input in
                xt_pinyin_predict(input.baseAddress, input.count,
                                 output.baseAddress, output.count, 1)
            }
        }
        precondition(blocked == 0 && blockedBuffer.allSatisfy { $0 == 0xCAFE })
        precondition(engine.composition == "zzzz")
        engine.clear()
        cases.append(["fixture": "bridge-refuses-active-zero-candidate-search", "passed": true])

        var seed: UInt64 = 0x585450524544
        for round in 0..<512 {
            var value = ""
            for _ in 0..<(1 + round % 20) {
                seed = seed &* 6364136223846793005 &+ 1
                value.unicodeScalars.append(Unicode.Scalar(0x4E00 + UInt32((seed >> 32) % 0x5100))!)
            }
            let values = engine.predictions(afterCommittedText: value, limit: round % 24)
            precondition(values.count <= min(round % 24, 20))
            precondition(Set(values).count == values.count && values.allSatisfy { !$0.isEmpty })
            precondition(engine.composition.isEmpty)
        }
        cases.append(["fixture": "deterministic-random-hanzi-history", "iterations": 512, "passed": true])

        xt_pinyin_close()
        precondition(engine.predictions(afterCommittedText: "中国").isEmpty)
        let missing = PinyinEngine(dictionaryURL: temporary.appendingPathComponent("missing.dat"),
                                   userDictionaryURL: temporary.appendingPathComponent("unused-user.dat"))
        precondition(!missing.available && missing.predictions(afterCommittedText: "中国").isEmpty)
        cases.append(["fixture": "closed-and-unavailable-decoder", "passed": true])

        let report: [String: Any] = [
            "feature": "native offline Hanzi continuation prediction", "passed": true,
            "source": "remote executable using fixed non-personal fixtures",
            "phoneRuntimeValidated": false, "cases": cases
        ]
        let bytes = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted])
        print(String(decoding: bytes, as: UTF8.self))
    }
}
