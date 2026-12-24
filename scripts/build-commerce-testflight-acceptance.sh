#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Internal TestFlight purchase acceptance only. This script never launches an app.
acceptance_root="build/CommerceTestFlightAcceptance"
mkdir -p "$acceptance_root"
acceptance_sources=()
for acceptance_file in Sources/ClipDeck/*.swift; do
  if [[ "$acceptance_file" != "Sources/ClipDeck/ClipDeckApp.swift" ]]; then
    acceptance_sources+=("$acceptance_file")
  fi
done
acceptance_sources+=("scripts/CommerceSandboxAcceptance.swift")
shasum -a 256 "${acceptance_sources[@]}" "$0" > "$acceptance_root/source.sha256"

for acceptance_arch in arm64 x86_64; do
  mkdir -p "$acceptance_root/$acceptance_arch"
  xcrun swiftc -parse-as-library -swift-version 5 -g -D APP_STORE \
    -target "$acceptance_arch-apple-macos14.0" \
    -module-name XiaotieTestFlightAcceptance \
    "${acceptance_sources[@]}" -o "$acceptance_root/$acceptance_arch/ClipDeck" \
    > "$acceptance_root/$acceptance_arch/build.log" 2>&1 || {
      tail -80 "$acceptance_root/$acceptance_arch/build.log"
      exit 1
    }
done

xcrun lipo -create "$acceptance_root/arm64/ClipDeck" \
  "$acceptance_root/x86_64/ClipDeck" -output "$acceptance_root/ClipDeck"
# swiftc invokes dsymutil before removing its temporary objects. Merge those
# complete per-architecture symbols rather than re-linking expired debug maps.
if [[ -e "$acceptance_root/ClipDeck.dSYM" ]]; then
  mv "$acceptance_root/ClipDeck.dSYM" \
    "$acceptance_root/ClipDeck.dSYM.previous-$(date +%Y%m%d-%H%M%S)"
fi
ditto "$acceptance_root/arm64/ClipDeck.dSYM" "$acceptance_root/ClipDeck.dSYM"
ditto "$acceptance_root/x86_64/ClipDeck.dSYM/Contents/Resources/Relocations" \
  "$acceptance_root/ClipDeck.dSYM/Contents/Resources/Relocations"
xcrun lipo -create \
  "$acceptance_root/arm64/ClipDeck.dSYM/Contents/Resources/DWARF/ClipDeck" \
  "$acceptance_root/x86_64/ClipDeck.dSYM/Contents/Resources/DWARF/ClipDeck" \
  -output "$acceptance_root/ClipDeck.dSYM/Contents/Resources/DWARF/ClipDeck"
{
  printf 'Verifying swiftc-generated dSYMs merged with lipo.\n'
  xcrun dwarfdump --verify "$acceptance_root/ClipDeck.dSYM"
} > "$acceptance_root/dsymutil.log" 2>&1
{
  file "$acceptance_root/ClipDeck"
  xcrun lipo -archs "$acceptance_root/ClipDeck"
  xcrun dwarfdump --uuid "$acceptance_root/ClipDeck"
  xcrun dwarfdump --uuid "$acceptance_root/ClipDeck.dSYM"
  xcrun vtool -show-build "$acceptance_root/ClipDeck"
} > "$acceptance_root/artifact-inspection.txt"
shasum -a 256 "$acceptance_root/ClipDeck" > "$acceptance_root/binary.sha256"
printf 'Built internal TestFlight purchase acceptance binary; no app launched.\n'
