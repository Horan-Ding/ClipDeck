#!/usr/bin/env python3
"""Run the production keyboard row builder in UIKit on an existing remote runtime.

Execute only on libin/ding, never the user's current Mac. Does not download a
runtime, use developer credentials, or access any physical device.
"""
from pathlib import Path
import hashlib
import json
import plistlib
import shutil
import subprocess


ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'build/keyboard-row-layout-uikit'
BUNDLE_ID = 'dev.xiaotie.rowlayoutsmoke'
SOURCES = ['Keyboard/UI/KeyboardRowLayout.swift', 'Keyboard/UI/KeyboardViews.swift',
           'Shared/DemoSnippet.swift', 'Validation/KeyboardRowLayoutSmoke.swift']


def run(args, timeout=180):
    r = subprocess.run(list(map(str, args)), capture_output=True, text=True, timeout=timeout)
    if r.returncode:
        print((r.stdout + r.stderr)[-10000:], flush=True)
        raise RuntimeError('Remote UIKit harness command failed: ' + str(args[0]))
    return r.stdout


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    runtimes = json.loads(run(['xcrun', 'simctl', 'list', 'runtimes', '--json']))['runtimes']
    available = [r for r in runtimes if r.get('isAvailable') and 'iOS' in r.get('name', '')]
    if not available:
        raise RuntimeError('No installed iOS Simulator runtime; nothing was downloaded')
    runtime = available[-1]
    types = json.loads(run(['xcrun', 'simctl', 'list', 'devicetypes', '--json']))['devicetypes']
    phone = next((t for t in types if t.get('name') == 'iPhone 16'), None)
    if phone is None:
        phone = [t for t in types if t.get('name', '').startswith('iPhone')][-1]
    app = OUT / 'KeyboardRowLayoutSmoke.app'
    app.mkdir(exist_ok=True)
    sdk = run(['xcrun', '--sdk', 'iphonesimulator', '--show-sdk-path']).strip()
    print('Compiling real production row builder for the installed Simulator runtime.', flush=True)
    run(['xcrun', '--sdk', 'iphonesimulator', 'swiftc', '-swift-version', '5', '-parse-as-library',
         '-target', 'arm64-apple-ios18.0-simulator', '-sdk', sdk,
         *[ROOT / source for source in SOURCES], '-o', app / 'KeyboardRowLayoutSmoke'])
    info = {'CFBundleIdentifier': BUNDLE_ID, 'CFBundleExecutable': 'KeyboardRowLayoutSmoke',
            'CFBundleName': 'KeyboardRowLayoutSmoke', 'CFBundleDisplayName': 'Keyboard Row UIKit Regression',
            'CFBundlePackageType': 'APPL', 'CFBundleVersion': '1', 'CFBundleShortVersionString': '1.0',
            'CFBundleInfoDictionaryVersion': '6.0', 'CFBundleSupportedPlatforms': ['iPhoneSimulator'],
            'LSRequiresIPhoneOS': True, 'MinimumOSVersion': '18.0', 'UIDeviceFamily': [1],
            'UILaunchScreen': {}, 'UISupportedInterfaceOrientations': ['UIInterfaceOrientationPortrait']}
    (app / 'Info.plist').write_bytes(plistlib.dumps(info))
    run(['codesign', '--force', '--sign', '-', str(app)])
    device = run(['xcrun', 'simctl', 'create', 'XiaoTie Row UIKit Regression',
                  phone['identifier'], runtime['identifier']]).strip()
    try:
        print('Booting an isolated temporary simulator using the existing runtime.', flush=True)
        run(['xcrun', 'simctl', 'boot', device])
        run(['xcrun', 'simctl', 'bootstatus', device, '-b'])
        run(['xcrun', 'simctl', 'install', device, app])
        log = run(['xcrun', 'simctl', 'launch', '--console', device, BUNDLE_ID])
        (OUT / 'console.log').write_text(log)
        data = Path(run(['xcrun', 'simctl', 'get_app_container', device, BUNDLE_ID, 'data']).strip())
        source_result = data / 'Documents/row-layout-result.json'
        result = json.loads(source_result.read_text())
        result.update({'compiledOn': 'libin', 'simulatorRuntime': runtime['name'],
                       'isolatedSimulatorUsed': True, 'runtimeDownloaded': False,
                       'localUserMacExecution': False, 'physicalDeviceAccessed': False,
                       'sourceSHA256': {s: hashlib.sha256((ROOT / s).read_bytes()).hexdigest() for s in SOURCES}})
        (OUT / 'result.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
        if not result['passed']:
            raise RuntimeError('UIKit row regression reported a failed assertion')
        print(json.dumps({'passed': True, 'checksPassed': result['checksPassed'],
                          'runtime': runtime['name'], 'actualUIKitExecution': True}, ensure_ascii=False), flush=True)
    finally:
        subprocess.run(['xcrun', 'simctl', 'shutdown', device], capture_output=True)
        subprocess.run(['xcrun', 'simctl', 'delete', device], capture_output=True)


if __name__ == '__main__':
    main()
