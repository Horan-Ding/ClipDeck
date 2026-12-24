#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/library-transfer
clipdeck_export_sources=()
for clipdeck_export_source in Sources/ClipDeck/*.swift; do
  if [[ "$clipdeck_export_source" != Sources/ClipDeck/ClipDeckApp.swift ]]; then clipdeck_export_sources+=("$clipdeck_export_source"); fi
done
xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 "${clipdeck_export_sources[@]}" scripts/library-transfer-export.swift -o build/library-transfer/ExportLibrary
printf 'Remote-only readonly exporter: %s\n' "$PWD/build/library-transfer/ExportLibrary"
