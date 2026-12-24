#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
clipdeck_sandbox_root="$PWD/build/sandbox-feasibility"
clipdeck_sandbox_sources=()
for clipdeck_sandbox_source in Sources/ClipDeck/*.swift; do
  if [[ "$clipdeck_sandbox_source" != Sources/ClipDeck/ClipDeckApp.swift ]]; then clipdeck_sandbox_sources+=("$clipdeck_sandbox_source"); fi
done
mkdir -p "$clipdeck_sandbox_root/小贴沙盒验证.app/Contents/MacOS" "$clipdeck_sandbox_root/小贴验收输入框.app/Contents/MacOS"
xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 "${clipdeck_sandbox_sources[@]}" scripts/sandbox-feasibility.swift -o "$clipdeck_sandbox_root/小贴沙盒验证.app/Contents/MacOS/ClipDeck"
xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 scripts/sandbox-receiver.swift -o "$clipdeck_sandbox_root/小贴验收输入框.app/Contents/MacOS/Receiver"
python3 - "$clipdeck_sandbox_root" <<'PY'
from pathlib import Path
import plistlib,sys
root=Path(sys.argv[1])
for name,identifier,executable in [('小贴沙盒验证','dev.clipdeck.sandboxcheck','ClipDeck'),('小贴验收输入框','dev.clipdeck.sandboxreceiver','Receiver')]:
    info={'CFBundleName':name,'CFBundleDisplayName':name,'CFBundleIdentifier':identifier,'CFBundleExecutable':executable,'CFBundlePackageType':'APPL','CFBundleShortVersionString':'0.1','CFBundleVersion':'1','LSMinimumSystemVersion':'14.0','NSHighResolutionCapable':True,'CloudKitContainerIdentifier':'','LSUIElement':executable=='ClipDeck'}
    (root/(name+'.app')/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
PY
printf 'Remote sandbox feasibility artifacts: %s\n' "$clipdeck_sandbox_root"
