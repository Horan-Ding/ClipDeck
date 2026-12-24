#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
python3 generate_project.py
mkdir -p build
python3 - <<'PY'
from pathlib import Path
import hashlib
paths = [p for folder in ['App', 'Extension', 'Shared', 'Keyboard'] for p in Path(folder).rglob('*')
         if p.is_file() and p.name != '.DS_Store']
paths += [Path('generate_project.py'), Path('build_remote.sh')]
Path('build/source.sha256').write_text(''.join(
    hashlib.sha256(p.read_bytes()).hexdigest() + '  ' + str(p) + '\n'
    for p in sorted(paths)))
PY
xcodebuild -project MobileAutoFillDemo.xcodeproj -scheme MobileAutoFillDemo \
  -configuration Debug -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedData -archivePath build/MobileAutoFillDemo.xcarchive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO archive \
  > build/archive.log 2>&1 || { tail -80 build/archive.log; exit 1; }
tar -czf build/MobileAutoFillDemo-unsigned.tar.gz -C build \
  MobileAutoFillDemo.xcarchive source.sha256 archive.log
shasum -a 256 build/MobileAutoFillDemo-unsigned.tar.gz
printf 'Built unsigned physical-device demo; no app launched.\n'
