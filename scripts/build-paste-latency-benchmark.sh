#!/bin/bash
set -euo pipefail
if [[ "${CLIPDECK_TEST_HOST:-}" != "libin" && "${CLIPDECK_TEST_HOST:-}" != "ding" ]]; then
  echo 'Set CLIPDECK_TEST_HOST only in the authorized remote SSH build.' >&2
  exit 2
fi
if [[ $# != 3 ]]; then
  echo 'Usage: build-paste-latency-benchmark.sh SOURCE_ROOT OUTPUT_ROOT baseline|candidate' >&2
  exit 2
fi
clipdeck_latency_source="$(cd "$1" && pwd)"
clipdeck_latency_output="$2"
clipdeck_latency_variant="$3"
clipdeck_latency_scripts="$(cd "$(dirname "$0")" && pwd)"
case "$clipdeck_latency_variant" in baseline|candidate) ;; *) exit 2 ;; esac
case "$clipdeck_latency_source" in /Users/dinghaoran/*) echo 'Refusing to compile on the user current Mac.' >&2; exit 2 ;; esac
mkdir -p "$clipdeck_latency_output/小贴沙盒验证.app/Contents/MacOS" "$clipdeck_latency_output/小贴验收输入框.app/Contents/MacOS"
clipdeck_latency_sources=()
for clipdeck_latency_file in "$clipdeck_latency_source"/Sources/ClipDeck/*.swift; do
  if [[ "$(basename "$clipdeck_latency_file")" != 'ClipDeckApp.swift' ]]; then
    clipdeck_latency_sources+=("$clipdeck_latency_file")
  fi
done
xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 \
  "${clipdeck_latency_sources[@]}" "$clipdeck_latency_scripts/paste-latency-protocol.swift" \
  "$clipdeck_latency_scripts/paste-latency-sender.swift" \
  -o "$clipdeck_latency_output/小贴沙盒验证.app/Contents/MacOS/ClipDeck" \
  > "$clipdeck_latency_output/sender-compile.log" 2>&1 || { tail -60 "$clipdeck_latency_output/sender-compile.log"; exit 1; }
xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 \
  "$clipdeck_latency_scripts/paste-latency-protocol.swift" "$clipdeck_latency_scripts/paste-latency-receiver.swift" \
  -o "$clipdeck_latency_output/小贴验收输入框.app/Contents/MacOS/Receiver" \
  > "$clipdeck_latency_output/receiver-compile.log" 2>&1 || { tail -60 "$clipdeck_latency_output/receiver-compile.log"; exit 1; }
python3 - "$clipdeck_latency_source" "$clipdeck_latency_output" "$clipdeck_latency_variant" "$clipdeck_latency_scripts" <<'PY'
from pathlib import Path
import hashlib,json,plistlib,sys
source,output,scripts=Path(sys.argv[1]),Path(sys.argv[2]),Path(sys.argv[4])
for name,identifier,executable in [('小贴沙盒验证','dev.clipdeck.sandboxcheck','ClipDeck'),('小贴验收输入框','dev.clipdeck.sandboxreceiver','Receiver')]:
    info={'CFBundleName':name,'CFBundleDisplayName':name,'CFBundleIdentifier':identifier,'CFBundleExecutable':executable,
          'CFBundlePackageType':'APPL','CFBundleShortVersionString':'0.1.0','CFBundleVersion':'1',
          'LSMinimumSystemVersion':'14.0','NSHighResolutionCapable':True,'CloudKitContainerIdentifier':'',
          'LSUIElement':executable=='ClipDeck','PasteLatencyVariant':sys.argv[3]}
    (output/(name+'.app')/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
paths=[p for p in sorted((source/'Sources/ClipDeck').glob('*.swift')) if p.name!='ClipDeckApp.swift']
paths += sorted(scripts.glob('paste-latency-*.swift'))
paths += [scripts/'build-paste-latency-benchmark.sh']
manifest={'variant':sys.argv[3],'compiledOn':'libin-or-ding','sourceSHA256':{str(p.relative_to(source)) if p.is_relative_to(source) else 'scripts/'+p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in paths},
          'binariesSHA256':{str(p.relative_to(output)):hashlib.sha256(p.read_bytes()).hexdigest() for p in output.rglob('*') if p.is_file() and p.name in ['ClipDeck','Receiver']},
          'signed':False,'launched':False,'clipboardOriginalRead':False}
(output/'build-manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
PY
echo "Built unsigned remote latency benchmark ($clipdeck_latency_variant); no App launched."
