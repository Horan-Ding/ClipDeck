#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift scripts/generate-icon.swift
iconutil -c icns build/AppIcon.iconset -o Assets/AppIcon.icns
swift build --configuration release
clipdeck_bin_dir="$(swift build --configuration release --show-bin-path)"
clipdeck_app="$PWD/build/小贴.app"
mkdir -p "$clipdeck_app/Contents/MacOS" "$clipdeck_app/Contents/Resources"
cp "$clipdeck_bin_dir/ClipDeck" "$clipdeck_app/Contents/MacOS/ClipDeck"
cp Assets/AppIcon.icns "$clipdeck_app/Contents/Resources/AppIcon.icns"
cp -R Resources/en.lproj Resources/zh-Hans.lproj "$clipdeck_app/Contents/Resources/"
python3 - "$PWD" "$clipdeck_app" <<'PY'
import plistlib, sys
from pathlib import Path
root, app = map(Path, sys.argv[1:])
info = plistlib.loads((root / "Configuration/Info.plist").read_bytes())
info["CFBundleIdentifier"] = "dev.clipdeck.local"
info["CloudKitContainerIdentifier"] = ""
(app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
PY
codesign --force --sign - "$clipdeck_app"
printf '\nLocal app: %s\n' "$clipdeck_app"
printf 'No iCloud signing is included. See docs/iCloud.md for the signed build.\n'
