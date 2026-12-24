#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
clipdeck_engine_app="$PWD/build/engine-acceptance/小贴引擎验收.app"
mkdir -p "$clipdeck_engine_app/Contents/MacOS"
clipdeck_engine_sources=()
for clipdeck_engine_source in Sources/ClipDeck/*.swift; do
  if [[ "$clipdeck_engine_source" != Sources/ClipDeck/ClipDeckApp.swift ]]; then
    clipdeck_engine_sources+=("$clipdeck_engine_source")
  fi
done
xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 "${clipdeck_engine_sources[@]}" "${3:-scripts/cloud-sync-engine-acceptance.swift}" -o "$clipdeck_engine_app/Contents/MacOS/ClipDeck"
python3 - "$clipdeck_engine_app" "${1:?bundle identifier}" "${2:?CloudKit container}" <<'PY'
import plistlib, sys
from pathlib import Path
app = Path(sys.argv[1])
info = plistlib.loads(Path('Configuration/Info.plist').read_bytes())
info['CFBundleIdentifier'] = sys.argv[2]
info['CloudKitContainerIdentifier'] = sys.argv[3]
info['CFBundleName'] = info['CFBundleDisplayName'] = '小贴引擎验收'
info.pop('CFBundleIconFile', None)
(app / 'Contents/Info.plist').write_bytes(plistlib.dumps(info))
PY
printf 'Unsigned remote CKSyncEngine acceptance runner: %s\n' "$clipdeck_engine_app"
