#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/production-clone
clipdeck_clone_sources=()
for clipdeck_clone_source in Sources/ClipDeck/*.swift; do
  if [[ "$clipdeck_clone_source" != Sources/ClipDeck/ClipDeckApp.swift ]]; then clipdeck_clone_sources+=("$clipdeck_clone_source"); fi
done
xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 "${clipdeck_clone_sources[@]}" scripts/production-clone-validation.swift -o build/production-clone/ValidateMigration
printf 'Remote-only offline migration validator: %s\n' "$PWD/build/production-clone/ValidateMigration"
