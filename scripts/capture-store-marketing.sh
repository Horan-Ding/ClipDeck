#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/StoreMarketing
capture_sources=()
for capture_file in Sources/ClipDeck/*.swift; do
  if [[ "$capture_file" != "Sources/ClipDeck/ClipDeckApp.swift" ]]; then capture_sources+=("$capture_file"); fi
done
swiftc -parse-as-library -swift-version 5 -target arm64-apple-macos14.0 -module-name XiaotieStoreMarketing \
  "${capture_sources[@]}" scripts/StoreMarketingCapture.swift -o build/StoreMarketing/capture \
  > build/StoreMarketing/build.log 2>&1 || { tail -60 build/StoreMarketing/build.log; exit 1; }
capture_attempt="$PWD/build/StoreMarketing/attempt-$(date +%Y%m%d-%H%M%S)"
build/StoreMarketing/capture "$capture_attempt" \
  > build/StoreMarketing/capture.log 2>&1 || { tail -60 build/StoreMarketing/capture.log; exit 1; }
if [[ -e build/StoreMarketing/screenshots ]]; then
  mv build/StoreMarketing/screenshots "build/StoreMarketing/previous-$(date +%Y%m%d-%H%M%S)"
fi
mv "$capture_attempt" build/StoreMarketing/screenshots
cat build/StoreMarketing/capture.log
