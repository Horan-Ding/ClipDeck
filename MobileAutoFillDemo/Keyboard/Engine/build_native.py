#!/usr/bin/env python3
"""Build the public Apache-2.0 decoder on an explicitly selected remote Mac.

No downloaded build script is executed. This small authored build driver uses
Xcode's public toolchain directly, builds the dictionary from its source, then
cross-compiles an arm64 iPhoneOS static library. Do not run on the user's Mac.
"""
from pathlib import Path
import concurrent.futures
import datetime
import hashlib
import json
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'Keyboard/Vendor/libgooglepinyin'
OUTPUT = ROOT / 'Keyboard/Vendor/libgooglepinyin-ios'
BUILD = ROOT / 'build/pinyin-native'
RESOURCE = ROOT / 'Keyboard/Resources/Pinyin'
ENGINE = ROOT / 'Keyboard/Engine'


def run(args):
    result = subprocess.run([str(a) for a in args], stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    if result.returncode:
        print(result.stdout[-16000:])
        raise RuntimeError('Command failed: ' + ' '.join(map(str, args)))
    return result.stdout


def compile_objects(platform, target):
    sdk = run(['xcrun', '--sdk', platform, '--show-sdk-path']).strip()
    folder = BUILD / platform
    folder.mkdir(parents=True, exist_ok=True)
    sources = sorted((SOURCE / 'src').glob('*.cpp'))
    def compile_one(source):
        out = folder / (source.stem + '.o')
        run(['xcrun', '--sdk', platform, 'clang++', '-target', target,
             '-isysroot', sdk, '-std=c++11', '-O2', '-DNDEBUG',
             '-Wno-format', '-Wno-deprecated-declarations', '-Wno-writable-strings',
             '-I', SOURCE / 'include', '-fvisibility=hidden',
             *(['-fapplication-extension'] if platform == 'iphoneos' else []),
             '-c', source, '-o', out])
        return out
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as executor:
        objects = list(executor.map(compile_one, sources))
    library = folder / 'libgooglepinyin.a'
    run(['xcrun', 'libtool', '-static', '-o', library, *objects])
    return library


def main():
    BUILD.mkdir(parents=True, exist_ok=True)
    OUTPUT.mkdir(parents=True, exist_ok=True)
    RESOURCE.mkdir(parents=True, exist_ok=True)
    host_library = compile_objects('macosx', 'arm64-apple-macos13.0')
    builder = BUILD / 'dictbuilder'
    run(['xcrun', '--sdk', 'macosx', 'clang++', '-target', 'arm64-apple-macos13.0',
         '-std=c++11', '-O2', '-DNDEBUG', '-I', SOURCE / 'include',
         SOURCE / 'tools/pinyinime_dictbuilder.cpp', host_library, '-o', builder])
    dictionary = RESOURCE / 'dict_pinyin.dat'
    run([builder, SOURCE / 'data/rawdict_utf16_65105_freq.txt',
         SOURCE / 'data/valid_utf16.txt', dictionary])
    ios_library = compile_objects('iphoneos', 'arm64-apple-ios18.0')
    destination = OUTPUT / 'libgooglepinyin.a'
    destination.write_bytes(ios_library.read_bytes())
    record = {
        'compiledAtUTC': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'toolchain': run(['xcodebuild', '-version']).strip(),
        'iphoneOSSDK': run(['xcrun', '--sdk', 'iphoneos', '--show-sdk-version']).strip(),
        'architecture': 'arm64', 'minimumIOS': '18.0',
        'engine': 'libgooglepinyin 0.1.2 / Android AOSP decoder',
        'dictionarySource': 'data/rawdict_utf16_65105_freq.txt and data/valid_utf16.txt from the same Apache-2.0 source archive',
        'libraryBytes': destination.stat().st_size,
        'librarySHA256': hashlib.sha256(destination.read_bytes()).hexdigest(),
        'dictionaryBytes': dictionary.stat().st_size,
        'dictionarySHA256': hashlib.sha256(dictionary.read_bytes()).hexdigest(),
        'networkAtRuntime': False, 'thirdPartyBuildScriptExecuted': False,
        'sourceFileSHA256': {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest()
                            for p in sorted(SOURCE.rglob('*')) if p.is_file()},
    }
    (OUTPUT / 'build-provenance.json').write_text(json.dumps(record, indent=2) + '\n')
    print(json.dumps({k: v for k, v in record.items() if k != 'sourceFileSHA256'}, indent=2))


if __name__ == '__main__':
    main()
