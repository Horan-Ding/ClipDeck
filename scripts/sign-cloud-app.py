#!/usr/bin/env python3
"""Sign an already remotely built app locally; never export a signing private key.

The provisioning profile must already include the App ID, CloudKit container,
development certificate and intended Mac. This script never builds or launches.
"""
import argparse
import datetime
import hashlib
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
from urllib.parse import urlsplit

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--app', required=True, type=Path)
parser.add_argument('--profile', required=True, type=Path)
parser.add_argument('--identity', required=True, help='SHA-1 of a local Keychain signing identity')
parser.add_argument('--container', required=True)
parser.add_argument('--environment', choices=['Development', 'Production'], default='Development')
parser.add_argument('--output', required=True, type=Path)
parser.add_argument('--sandbox', action='store_true', help='Sign only the isolated SandboxCandidate with public sandbox permissions')
parser.add_argument('--website-license-test', action='store_true', help='Sign only the isolated website license preview for CloudKit Development')
parser.add_argument('--license-endpoint', help='HTTPS endpoint for the website license test')
parser.add_argument('--license-api-token-file', type=Path, help='Read the CloudKit client API token from a local file')
args = parser.parse_args()
if args.website_license_test:
    if args.sandbox or args.environment != 'Development' or not args.license_endpoint or not args.license_api_token_file:
        parser.error('The website license test requires Development, an HTTPS endpoint and a CloudKit client token file')
    endpoint = urlsplit(args.license_endpoint)
    if endpoint.scheme != 'https' or not endpoint.hostname or endpoint.username or endpoint.password or endpoint.query or endpoint.fragment:
        parser.error('The website license test endpoint must be an HTTPS URL')
    token = args.license_api_token_file.read_text().strip()
    if not token or any(character.isspace() for character in token):
        parser.error('The CloudKit client token file must contain exactly one token')
elif args.license_endpoint or args.license_api_token_file:
    parser.error('License options require --website-license-test')
profile = plistlib.loads(subprocess.check_output(['security', 'cms', '-D', '-i', str(args.profile)]))
entitlements = profile['Entitlements']
team = profile['TeamIdentifier'][0]
app_id = entitlements['com.apple.application-identifier']
prefix = profile['ApplicationIdentifierPrefix'][0] + '.'
if not app_id.startswith(prefix) or '*' in app_id:
    parser.error('An explicit macOS App ID provisioning profile is required')
bundle_id = app_id[len(prefix):]
if profile['ExpirationDate'] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
    parser.error('Provisioning profile is expired')
if args.identity.upper() not in {hashlib.sha1(cert).hexdigest().upper() for cert in profile['DeveloperCertificates']}:
    parser.error('The profile does not authorize the requested signing certificate')
if args.container not in entitlements.get('com.apple.developer.icloud-container-identifiers', []):
    parser.error('The profile does not authorize this CloudKit container')
services = entitlements.get('com.apple.developer.icloud-services', [])
if services != '*' and 'CloudKit' not in services:
    parser.error('The profile does not authorize CloudKit')
allowed_environments = entitlements.get('com.apple.developer.icloud-container-environment', [])
if isinstance(allowed_environments, str):
    allowed_environments = [allowed_environments]
environment = args.environment
if environment not in allowed_environments:
    parser.error('The profile does not authorize the requested CloudKit environment')
if args.output.exists():
    parser.error('Output already exists; use a fresh destination')
if not (args.app / 'Contents/MacOS/ClipDeck').is_file():
    parser.error('Input must be a remotely built 小贴 app')
info = plistlib.loads((args.app / 'Contents/Info.plist').read_bytes())
if args.sandbox and (bundle_id != 'dev.clipdeck.sandboxcheck' or info.get('CFBundleIdentifier') != bundle_id or not info.get('XiaotieSandboxCandidate')):
    parser.error('--sandbox requires a matching dedicated SandboxCandidate App ID and profile')
if args.website_license_test:
    if bundle_id != 'dev.clipdeck.direct.licensepreview' or info.get('CFBundleIdentifier') != bundle_id:
        parser.error('The website license test requires the matching isolated preview App ID and profile')
    if not profile.get('ProvisionedDevices'):
        parser.error('The website license test requires a device-bound development profile')
shutil.copytree(args.app, args.output)
info_path = args.output / 'Contents/Info.plist'
info['CFBundleIdentifier'] = bundle_id
if args.website_license_test:
    info['XiaotieLicenseContainer'] = args.container
    info['XiaotieLicenseEndpoint'] = args.license_endpoint
    info['XiaotieLicenseAPIToken'] = token
else:
    info['CloudKitContainerIdentifier'] = args.container
    info['CloudKitEnvironment'] = environment
info_path.write_bytes(plistlib.dumps(info))
shutil.copyfile(args.profile, args.output / 'Contents/embedded.provisionprofile')
signed = {
    'com.apple.application-identifier': app_id,
    'com.apple.developer.team-identifier': team,
    'com.apple.developer.icloud-container-identifiers': [args.container],
    'com.apple.developer.icloud-services': ['CloudKit'],
    'com.apple.developer.icloud-container-environment': environment,
}
if args.sandbox:
    signed.update({
        'com.apple.security.app-sandbox': True,
        'com.apple.security.network.client': True,
        'com.apple.security.files.user-selected.read-write': True,
        'com.apple.security.files.bookmarks.app-scope': True,
    })
if environment == 'Development':
    signed['com.apple.developer.icloud-container-development-container-identifiers'] = [args.container]
if 'com.apple.developer.aps-environment' in entitlements:
    signed['com.apple.developer.aps-environment'] = entitlements['com.apple.developer.aps-environment']
with tempfile.TemporaryDirectory(prefix='xiaotie-sign-') as temp:
    path = Path(temp) / 'entitlements.plist'
    path.write_bytes(plistlib.dumps(signed))
    # Keep the app's identity stable across same-team certificate renewals.
    requirement = f'=designated => anchor apple generic and identifier "{bundle_id}" and certificate leaf[subject.OU] = "{team}"'
    subprocess.run(['codesign', '--force', '--options', 'runtime', '--sign', args.identity,
                    '--requirements', requirement,
                    '--entitlements', str(path), str(args.output)], check=True)
subprocess.run(['codesign', '--verify', '--strict', '--verbose=2', str(args.output)], check=True)
print(f'Signed {bundle_id}, team {team}, CloudKit {environment}.')
