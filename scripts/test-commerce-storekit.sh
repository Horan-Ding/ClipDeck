#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
python3 scripts/generate-project.py
xcodebuild -project ClipDeck.xcodeproj -scheme CommerceTests -configuration CommerceCandidate \
  -destination 'platform=macOS' -derivedDataPath "$PWD/build/CommerceTests/DerivedData" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= ENABLE_HARDENED_RUNTIME=NO test > build/commerce-storekit.log 2>&1 || {
  tail -80 build/commerce-storekit.log; exit 1;
}
tail -15 build/commerce-storekit.log
