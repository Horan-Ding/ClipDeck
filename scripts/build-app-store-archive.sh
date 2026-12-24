#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/generate-project.py
mkdir -p build/AppStore
xcodebuild -project ClipDeck.xcodeproj -scheme AppStore -configuration AppStore \
  -destination 'generic/platform=macOS' -derivedDataPath "$PWD/build/AppStore/DerivedData" \
  -archivePath "$PWD/build/AppStore/小贴.xcarchive" CODE_SIGNING_ALLOWED=NO archive \
  > build/AppStore/archive.log 2>&1 || { tail -70 build/AppStore/archive.log; exit 1; }
printf 'Unsigned App Store archive: %s\n' "$PWD/build/AppStore/小贴.xcarchive"
