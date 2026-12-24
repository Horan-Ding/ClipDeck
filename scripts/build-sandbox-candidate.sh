#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
clipdeck_candidate_configuration="${1:-SandboxCandidate}"
case "$clipdeck_candidate_configuration" in SandboxCandidate|SandboxCloudCandidate|SandboxProductionCandidate|CommerceCandidate) ;; *) exit 2 ;; esac
clipdeck_candidate_output="$PWD/build/$clipdeck_candidate_configuration"
python3 scripts/generate-project.py
xcodebuild -project ClipDeck.xcodeproj -scheme "$clipdeck_candidate_configuration" -configuration "$clipdeck_candidate_configuration" \
  -derivedDataPath "$clipdeck_candidate_output/DerivedData" CODE_SIGNING_ALLOWED=NO build \
  > "$clipdeck_candidate_output-build.log" 2>&1 || { tail -80 "$clipdeck_candidate_output-build.log"; exit 1; }
clipdeck_candidate_name="小贴沙盒验证"
if [[ "$clipdeck_candidate_configuration" == CommerceCandidate ]]; then clipdeck_candidate_name="小贴购买验证"; fi
clipdeck_candidate_app="$clipdeck_candidate_output/DerivedData/Build/Products/$clipdeck_candidate_configuration/$clipdeck_candidate_name.app"
test -f "$clipdeck_candidate_app/Contents/MacOS/ClipDeck"
python3 - "$clipdeck_candidate_app" "$clipdeck_candidate_configuration" <<'PY'
from pathlib import Path
import plistlib,sys
app=Path(sys.argv[1]); path=app/'Contents/Info.plist'
info=plistlib.loads(path.read_bytes())
assert info['CFBundleIdentifier']==('dev.clipdeck.commercecandidate' if sys.argv[2]=='CommerceCandidate' else 'dev.clipdeck.sandboxcheck')
info['CFBundleName']='小贴购买验证' if sys.argv[2]=='CommerceCandidate' else '小贴沙盒验证'
info['CFBundleDisplayName']=info['CFBundleName']
info['CloudKitContainerIdentifier']='' if sys.argv[2] in ['SandboxCandidate', 'CommerceCandidate'] else 'iCloud.dev.clipdeck.local'
info['CloudKitEnvironment']='Production' if sys.argv[2]=='SandboxProductionCandidate' else 'Development'
if sys.argv[2]=='SandboxProductionCandidate':
    info['LegacyCloudKitContainerIdentifier']='iCloud.dev.clipdeck.local'
    info['LegacyCloudKitZone']='XiaotieSync-v2'
info['XiaotieSandboxCandidate']=True
info['CFBundleVersion']={'SandboxCandidate':'20','SandboxCloudCandidate':'27','SandboxProductionCandidate':'28','CommerceCandidate':'30'}[sys.argv[2]]
path.write_bytes(plistlib.dumps(info))
PY
printf 'Unsigned complete sandbox candidate: %s\n' "$clipdeck_candidate_app"
