#!/usr/bin/env python3
"""Run meaningful decoder and Swift-adapter checks only on libin/ding."""
from pathlib import Path
import json
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / 'build/pinyin-native'
ENGINE = ROOT / 'Keyboard/Engine'
DRIVER = r'''
import Foundation

@main
struct EngineValidation {
    @MainActor static func main() throws {
        let arguments = CommandLine.arguments
        let dictionary = URL(fileURLWithPath: arguments[1])
        let temporary = URL(fileURLWithPath: arguments[2], isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let engine = PinyinEngine(dictionaryURL: dictionary,
                                  userDictionaryURL: temporary.appendingPathComponent("user.dat"))
        precondition(engine.available, "Dictionary must load")
        var results: [[String: Any]] = []
        let fixtures: [(String, String)] = [
            ("nihao", "你好"), ("zhongguo", "中国"), ("zhongwen", "中文"),
            ("shurufa", "输入法"), ("woaizhongguo", "我爱中国"),
            ("jintiantianqihenhao", "今天天气很好")
        ]
        for (spelling, expected) in fixtures {
            FileHandle.standardError.write(Data(("Validating fixture: " + spelling + "\n").utf8))
            engine.clear()
            engine.input(spelling)
            let values = engine.candidates.map(\.text)
            precondition(values.contains(expected), "Missing expected Hanzi candidate for fixture")
            let index = values.firstIndex(of: expected)!
            let committed = engine.selectCandidate(at: index)
            precondition(committed == expected, "Selection must emit actual Hanzi")
            precondition(engine.composition.isEmpty, "Complete selection clears composition")
            results.append(["fixture": spelling, "expected": expected, "candidateFound": true, "committed": committed!])
        }
        engine.input("nihaozhongguo")
        let partialIndex = engine.candidates.firstIndex(where: { $0.text == "你好" })
        precondition(partialIndex != nil, "Partial candidate must be available")
        precondition(engine.selectCandidate(at: partialIndex!) == "你好")
        precondition(engine.composition == "zhongguo", "Remaining pinyin must not be lost")
        precondition(engine.candidates.contains(where: { $0.text == "中国" }))
        results.append(["fixture": "partial-selection", "remaining": engine.composition, "passed": true])
        engine.backspace()
        precondition(engine.composition == "zhonggu")
        engine.input("o")
        precondition(engine.candidates.contains(where: { $0.text == "中国" }))
        results.append(["fixture": "backspace-and-retype", "passed": true])
        engine.clear()
        FileHandle.standardError.write(Data("Validating length/index bounds\n".utf8))
        engine.input("zzzzzz")
        let raw = engine.commitRaw()
        precondition(raw == "zzzzzz" && engine.composition.isEmpty)
        precondition(engine.candidates.isEmpty)
        results.append(["fixture": "raw-and-reset", "passed": true])
        FileHandle.standardError.write(Data("Validating long repeating input\n".utf8))
        engine.input(String(repeating: "a", count: 80))
        precondition(engine.composition.count == 39, "Input must respect native bound")
        engine.clear()
        precondition(engine.selectCandidate(at: -1) == nil)
        precondition(engine.selectCandidate(at: 10000) == nil)
        results.append(["fixture": "length-and-index-bounds", "passed": true])
        var seed: UInt64 = 0x58312
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz'")
        for round in 0..<512 {
            engine.clear()
            var input = ""
            for _ in 0..<(1 + round % 39) {
                seed = seed &* 6364136223846793005 &+ 1
                input.append(alphabet[Int((seed >> 32) % UInt64(alphabet.count))])
            }
            engine.input(input)
            if !engine.candidates.isEmpty {
                let choice = round % engine.candidates.count
                _ = engine.selectCandidate(at: choice)
            }
            if !engine.composition.isEmpty { engine.backspace() }
            _ = engine.commitRaw()
            precondition(engine.composition.isEmpty)
        }
        results.append(["fixture": "deterministic-random-keys-and-selection", "iterations": 512, "passed": true])
        let missing = PinyinEngine(dictionaryURL: temporary.appendingPathComponent("missing.dat"),
                                   userDictionaryURL: temporary.appendingPathComponent("unused.dat"))
        precondition(!missing.available)
        missing.input("nihao")
        precondition(missing.candidates.isEmpty && missing.commitRaw() == "nihao")
        results.append(["fixture": "missing-resource-fallback", "passed": true])
        let report: [String: Any] = ["engine": "libgooglepinyin 0.1.2 / Swift adapter", "source": "remote executable with fixed non-personal fixtures", "cases": results, "passed": true, "phoneKeyboardRuntimeValidated": false]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }
}
'''


def run(args):
    result = subprocess.run([str(a) for a in args], stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True)
    if result.returncode:
        print(result.stdout[-18000:] + result.stderr[-18000:])
        raise SystemExit(result.returncode)
    return result.stdout


def main():
    sanitized = '--sanitize' in sys.argv
    driver = BUILD / 'EngineValidation.swift'
    driver.write_text(DRIVER)
    bridge = BUILD / 'XTPinyinBridge-host.o'
    sanitizer_flags = ['-fsanitize=address', '-fno-omit-frame-pointer', '-g'] if sanitized else []
    run(['xcrun', '--sdk', 'macosx', 'clang++', '-std=c++11', '-O2', '-DNDEBUG', *sanitizer_flags,
         '-I', ROOT / 'Keyboard/Vendor/libgooglepinyin/include', '-c',
         ENGINE / 'XTPinyinBridge.cpp', '-o', bridge])
    native_library = BUILD / 'macosx/libgooglepinyin.a'
    if sanitized:
        folder = BUILD / 'sanitized'
        folder.mkdir(exist_ok=True)
        objects = []
        for source in sorted((ROOT / 'Keyboard/Vendor/libgooglepinyin/src').glob('*.cpp')):
            obj = folder / (source.stem + '.o')
            run(['xcrun', '--sdk', 'macosx', 'clang++', '-std=c++11', '-O1', '-DNDEBUG',
                 *sanitizer_flags, '-Wno-format', '-Wno-writable-strings',
                 '-I', ROOT / 'Keyboard/Vendor/libgooglepinyin/include', '-c', source, '-o', obj])
            objects.append(obj)
        native_library = folder / 'libgooglepinyin.a'
        run(['xcrun', 'libtool', '-static', '-o', native_library, *objects])
    executable = BUILD / ('engine-validation-asan' if sanitized else 'engine-validation')
    run(['xcrun', '--sdk', 'macosx', 'swiftc', '-parse-as-library', '-O',
         *(['-sanitize=address'] if sanitized else []),
         '-import-objc-header', ENGINE / 'XTPinyinBridge.h',
         ENGINE / 'PinyinEngine.swift', driver, bridge,
         native_library, '-lc++', '-o', executable])
    output = run([executable, ROOT / 'Keyboard/Resources/Pinyin/dict_pinyin.dat', BUILD / 'fixture-private'])
    report = json.loads(output)
    report['addressSanitizerEnabled'] = sanitized
    (BUILD / ('validation-asan-result.json' if sanitized else 'validation-result.json')).write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
