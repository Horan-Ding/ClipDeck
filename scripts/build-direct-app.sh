#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

output="$PWD/build/Direct"
identity="${XIAOTIE_DEVELOPER_ID_IDENTITY:--}"
license_build="${XIAOTIE_DIRECT_LICENSE_BUILD:-release}"
export XIAOTIE_CLIPBOARD_CONTAINER="${XIAOTIE_CLIPBOARD_CONTAINER:-iCloud.dev.clipdeck.local}"
flags=(-Xswiftc -DDIRECT_DIST)
case "$license_build" in
    off) ;;
    candidate)
        flags+=(-Xswiftc -DDIRECT_LICENSE -Xswiftc -DDIRECT_LICENSE_CANDIDATE)
        ;;
    release)
        flags+=(-Xswiftc -DDIRECT_LICENSE)
        : "${XIAOTIE_LICENSE_CONTAINER:?Set the CloudKit license container}"
        : "${XIAOTIE_LICENSE_API_TOKEN:?Set the CloudKit client API token}"
        : "${XIAOTIE_LICENSE_ENDPOINT:?Set the HTTPS license URL}"
        : "${XIAOTIE_DIRECT_PROVISIONING_PROFILE:?Set the Developer ID profile path}"
        [[ "$identity" != '-' ]] || { echo 'A licensed release requires Developer ID signing' >&2; exit 1; }
        ;;
    *) echo 'XIAOTIE_DIRECT_LICENSE_BUILD must be off, candidate, or release' >&2; exit 1 ;;
esac
if [[ "$license_build" != off ]]; then output="$PWD/build/DirectLicense/$license_build"; fi
output="${XIAOTIE_DIRECT_OUTPUT_DIR:-$output}"
prebuilt="${XIAOTIE_DIRECT_PREBUILT_BIN_DIR:-}"
scratch="$output/SwiftPM"
app="$output/小贴官网版.app"
if [[ "$license_build" == candidate ]]; then app="$output/小贴官网授权预览.app"; fi
helper="$app/Contents/Library/LoginItems/小贴直贴助手.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$helper/Contents/MacOS"

if [[ -n "$prebuilt" ]]; then
    [[ "$license_build" == release ]] || { echo 'Prebuilt binaries are for website releases' >&2; exit 1; }
    for binary in ClipDeck DirectPasteHelper; do
        xcrun lipo "$prebuilt/$binary" -verify_arch arm64 x86_64
    done
    cp "$prebuilt/ClipDeck" "$app/Contents/MacOS/ClipDeck"
    cp "$prebuilt/DirectPasteHelper" "$helper/Contents/MacOS/DirectPasteHelper"
else
    swift build --scratch-path "$scratch" --configuration release "${flags[@]}"
    bin_dir="$(swift build --scratch-path "$scratch" --configuration release --show-bin-path)"
    cp "$bin_dir/ClipDeck" "$app/Contents/MacOS/ClipDeck"
    xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -DDIRECT_PASTE_HELPER \
        Sources/ClipDeck/DirectPasteIPC.swift Sources/DirectPasteHelper/main.swift \
        -o "$helper/Contents/MacOS/DirectPasteHelper"
fi
cp Assets/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp Configuration/PrivacyInfo.xcprivacy "$app/Contents/Resources/PrivacyInfo.xcprivacy"
cp -R Resources/en.lproj Resources/zh-Hans.lproj "$app/Contents/Resources/"

python3 - "$app" "$helper" "$license_build" <<'PY'
from pathlib import Path
import os
import plistlib
import re
import sys
import urllib.parse

app, helper = map(Path, sys.argv[1:3])
license_build = sys.argv[3]
info = plistlib.loads(Path('Configuration/Info.plist').read_bytes())
info.update(CFBundleIdentifier='dev.clipdeck.direct', CFBundleDisplayName='小贴官网版',
            CFBundleShortVersionString='0.7.14', CFBundleVersion='45',
            CloudKitContainerIdentifier='', CloudKitEnvironment='Production')
if license_build != 'off':
    info.update(CFBundleShortVersionString='0.8.1', CFBundleVersion='47')
if license_build == 'candidate':
    info.update(CFBundleIdentifier='dev.clipdeck.direct.licensepreview', CFBundleDisplayName='小贴官网授权预览')
if license_build == 'release':
    container = os.environ['XIAOTIE_LICENSE_CONTAINER']
    clipboard_container = os.environ['XIAOTIE_CLIPBOARD_CONTAINER']
    if container == clipboard_container:
        raise SystemExit('Clipboard sync and licensing need separate CloudKit containers')
    containers = [clipboard_container, container]
    endpoint = os.environ['XIAOTIE_LICENSE_ENDPOINT']
    parsed = urllib.parse.urlsplit(endpoint)
    if not re.fullmatch(r'iCloud\.[a-zA-Z0-9.-]+', container) or parsed.scheme != 'https' or not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment:
        raise SystemExit('Invalid license container or HTTPS endpoint')
    info.update(CloudKitContainerIdentifier=clipboard_container,
                LegacyCloudKitContainerIdentifier=clipboard_container, LegacyCloudKitZone='XiaotieSync-v2',
                XiaotieLicenseContainer=container,
                XiaotieLicenseEndpoint=endpoint, XiaotieLicenseAPIToken=os.environ['XIAOTIE_LICENSE_API_TOKEN'])
    profile_path = os.environ['XIAOTIE_DIRECT_PROVISIONING_PROFILE']
    import subprocess
    profile = plistlib.loads(subprocess.check_output(['/usr/bin/security', 'cms', '-D', '-i', profile_path]))
    from datetime import datetime, timezone
    if not profile.get('ProvisionsAllDevices') or profile.get('ProvisionedDevices'):
        raise SystemExit('A Developer ID profile must cover Macs outside the development device list')
    if profile['ExpirationDate'].replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc):
        raise SystemExit('The Developer ID profile has expired')
    permitted = profile['Entitlements']
    app_id = permitted.get('com.apple.application-identifier', '')
    team = permitted.get('com.apple.developer.team-identifier', '')
    if not team or app_id != f'{team}.dev.clipdeck.direct':
        raise SystemExit('Profile does not authorize the website App ID')
    if not set(containers) <= set(permitted.get('com.apple.developer.icloud-container-identifiers', [])):
        raise SystemExit('Profile must authorize both the clipboard and license containers')
    environment = permitted.get('com.apple.developer.icloud-container-environment', [])
    if isinstance(environment, str):
        environment = [environment]
    services = permitted.get('com.apple.developer.icloud-services', [])
    if isinstance(services, str):
        services = [services]
    if 'Production' not in environment or not {'CloudKit', '*'}.intersection(services):
        raise SystemExit('Profile does not authorize production CloudKit')
    entitlements = {'com.apple.application-identifier': app_id,
                    'com.apple.developer.team-identifier': team,
                    'com.apple.developer.icloud-container-identifiers': containers,
                    'com.apple.developer.icloud-container-environment': 'Production',
                    'com.apple.developer.icloud-services': ['CloudKit']}
    if permitted.get('com.apple.developer.aps-environment') == 'production':
        entitlements['com.apple.developer.aps-environment'] = 'production'
    (app.parent / 'DirectLicense.entitlements').write_bytes(plistlib.dumps(entitlements))
(app / 'Contents/Info.plist').write_bytes(plistlib.dumps(info))
# Keep the helper version independent so a host-only update can preserve its code identity.
helper_info = {key: info[key] for key in ('CFBundlePackageType', 'LSMinimumSystemVersion', 'LSUIElement')}
helper_info.update(CFBundleShortVersionString='0.7.8', CFBundleVersion='39')
helper_info.update(CFBundleName='小贴直贴助手', CFBundleDisplayName='小贴直贴助手',
                   CFBundleIdentifier='dev.clipdeck.direct.helper', CFBundleExecutable='DirectPasteHelper')
(helper / 'Contents/Info.plist').write_bytes(plistlib.dumps(helper_info))
PY

if [[ "$identity" == '-' ]]; then
    signature=(--sign -)
else
    signature=(--sign "$identity" --timestamp)
fi
codesign --force --options runtime "${signature[@]}" "$helper"
if [[ "$license_build" == release ]]; then
    cp "$XIAOTIE_DIRECT_PROVISIONING_PROFILE" "$app/Contents/embedded.provisionprofile"
    signature+=(--entitlements "$output/DirectLicense.entitlements")
else
    rm -f "$app/Contents/embedded.provisionprofile"
fi
codesign --force --options runtime "${signature[@]}" "$app"
codesign --verify --deep --strict "$app"
if [[ "$license_build" == release ]]; then
    codesign -dv --verbose=4 "$app" 2>&1 | awk '/^Authority=Developer ID Application:/ { found = 1 } END { exit !found }' || { echo "Website releases require a Developer ID Application signature" >&2; exit 1; }
fi
printf '\nDirect distribution build: %s\n' "$app"
