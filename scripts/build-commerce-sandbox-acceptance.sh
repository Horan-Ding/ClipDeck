#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/CommerceSandboxAcceptance
acceptance_sources=()
for acceptance_file in Sources/ClipDeck/*.swift; do
  if [[ "$acceptance_file" != "Sources/ClipDeck/ClipDeckApp.swift" ]]; then acceptance_sources+=("$acceptance_file"); fi
done
swiftc -parse-as-library -swift-version 5 -D APP_STORE -module-name XiaotieSandboxAcceptance \
  "${acceptance_sources[@]}" scripts/CommerceSandboxAcceptance.swift \
  -o build/CommerceSandboxAcceptance/SandboxCommerceAcceptance \
  > build/CommerceSandboxAcceptance/build.log 2>&1 || { tail -60 build/CommerceSandboxAcceptance/build.log; exit 1; }
printf 'Built isolated Sandbox acceptance UI; no app launched.\n'
