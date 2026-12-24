#!/usr/bin/env python3
"""Compile/run prediction checks only on the selected remote libin/ding Mac."""
from pathlib import Path
import concurrent.futures
import hashlib
import json
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build/prediction-validation'
ENGINE = ROOT / 'Keyboard/Engine'
VENDOR = ROOT / 'Keyboard/Vendor/libgooglepinyin'


def run(arguments):
    value = subprocess.run([str(a) for a in arguments], capture_output=True, text=True)
    if value.returncode:
        print((value.stdout + value.stderr)[-16000:])
        raise SystemExit(value.returncode)
    return value.stdout


def main():
    sanitized = '--sanitize' in sys.argv
    variant = BUILD / ('asan' if sanitized else 'normal')
    variant.mkdir(parents=True, exist_ok=True)
    flags = ['-fsanitize=address', '-fno-omit-frame-pointer', '-g'] if sanitized else []
    sources = sorted((VENDOR / 'src').glob('*.cpp'))
    def compile_one(source):
        obj = variant / (source.stem + '.o')
        run(['xcrun', '--sdk', 'macosx', 'clang++', '-std=c++11', '-O1', '-DNDEBUG',
             *flags, '-Wno-format', '-Wno-writable-strings', '-Wno-deprecated-declarations',
             '-I', VENDOR / 'include', '-c', source, '-o', obj])
        return obj
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as executor:
        objects = list(executor.map(compile_one, sources))
    library = variant / 'libgooglepinyin.a'
    run(['xcrun', 'libtool', '-static', '-o', library, *objects])
    bridge = variant / 'XTPinyinBridge.o'
    run(['xcrun', '--sdk', 'macosx', 'clang++', '-std=c++11', '-O1', '-DNDEBUG',
         *flags, '-I', VENDOR / 'include', '-c', ENGINE / 'XTPinyinBridge.cpp', '-o', bridge])
    executable = variant / 'prediction-smoke'
    run(['xcrun', '--sdk', 'macosx', 'swiftc', '-swift-version', '5', '-parse-as-library', '-O',
         *(['-sanitize=address'] if sanitized else []), '-import-objc-header', ENGINE / 'XTPinyinBridge.h',
         ENGINE / 'PinyinEngine.swift', ROOT / 'Validation/PinyinPredictionSmoke.swift',
         bridge, library, '-lc++', '-o', executable])
    result = json.loads(run([executable, ROOT / 'Keyboard/Resources/Pinyin/dict_pinyin.dat', variant / 'fixture-private']))
    result['addressSanitizerEnabled'] = sanitized
    result['sourceSHA256'] = {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest()
                              for p in [ENGINE / 'PinyinEngine.swift', ENGINE / 'XTPinyinBridge.h',
                                        ENGINE / 'XTPinyinBridge.cpp', ROOT / 'Validation/PinyinPredictionSmoke.swift']}
    (variant / 'result.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    # Existing engine regression runner can reuse this independently built host library.
    host = ROOT / 'build/pinyin-native/macosx'
    host.mkdir(parents=True, exist_ok=True)
    if not sanitized:
        (host / 'libgooglepinyin.a').write_bytes(library.read_bytes())
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
