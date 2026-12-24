#!/usr/bin/env python3
"""Locally sign a remotely compiled store archive and create its upload package.

Never builds or launches the app, exports private keys, or submits App Review.
"""
import argparse
import datetime
import hashlib
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--archive',type=Path,required=True)
parser.add_argument('--output',type=Path,required=True)
parser.add_argument('--profile',type=Path,required=True)
parser.add_argument('--identity',required=True,help='Application distribution identity SHA1')
parser.add_argument('--installer-identity',required=True,help='Mac Installer Distribution identity SHA1')
args=parser.parse_args()
profile=plistlib.loads(subprocess.check_output(['security','cms','-D','-i',str(args.profile)]))
ent=profile['Entitlements']; team=profile['TeamIdentifier'][0]
if profile.get('ProvisionedDevices') or profile.get('ProvisionsAllDevices') or ent.get('get-task-allow') or ent.get('com.apple.security.get-task-allow'):
    parser.error('A Mac App Store distribution profile is required; device/developer profiles are not accepted')
if not {'OSX','macOS'}.intersection(profile.get('Platform',[])): parser.error('A macOS distribution profile is required')
if profile['ExpirationDate']<=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None): parser.error('Expired profile')
if args.identity.upper() not in {hashlib.sha1(c).hexdigest().upper() for c in profile['DeveloperCertificates']}: parser.error('Application signing certificate not included in profile')
bundle='dev.clipdeck.local'; container='iCloud.dev.clipdeck.local'
if ent.get('com.apple.application-identifier')!=team+'.'+bundle: parser.error('Wrong explicit store App ID')
environments=ent.get('com.apple.developer.icloud-container-environment',[])
if isinstance(environments,str): environments=[environments]
if 'Production' not in environments or container not in ent.get('com.apple.developer.icloud-container-identifiers',[]): parser.error('Production CloudKit not authorized')
services=ent.get('com.apple.developer.icloud-services',[])
if services!='*' and 'CloudKit' not in services: parser.error('CloudKit service not authorized')
if ent.get('com.apple.developer.aps-environment')!='production': parser.error('Production push entitlement required')
source=args.archive/'Products/Applications/小贴.app'
info=plistlib.loads((source/'Contents/Info.plist').read_bytes())
if info.get('CFBundleIdentifier')!=bundle or info.get('CloudKitContainerIdentifier')!=container or info.get('CloudKitEnvironment')!='Production' or info.get('XiaotieSandboxCandidate'): parser.error('Only the formal AppStore archive may be signed')
if info.get('LSApplicationCategoryType')!='public.app-category.productivity' or not (source/'Contents/Resources/PrivacyInfo.xcprivacy').is_file(): parser.error('Store metadata or privacy manifest missing')
strings=subprocess.check_output(['strings','-a',str(source/'Contents/MacOS/ClipDeck')])
if any(s in strings for s in [b'--candidate-acceptance',b'--cloud-operation',b'--demo',b'--diagnostics']): parser.error('Test CLI entrypoint present in shipping binary')
privacy=plistlib.loads((source/'Contents/Resources/PrivacyInfo.xcprivacy').read_bytes())
reasons={item['NSPrivacyAccessedAPIType']:set(item.get('NSPrivacyAccessedAPITypeReasons',[])) for item in privacy.get('NSPrivacyAccessedAPITypes',[])}
if 'CA92.1' not in reasons.get('NSPrivacyAccessedAPICategoryUserDefaults',set()): parser.error('App preferences require the approved UserDefaults reason')
if b'systemUptime' in strings and '35F9.1' not in reasons.get('NSPrivacyAccessedAPICategorySystemBootTime',set()): parser.error('The in-app elapsed-time clock requires the approved system boot time reason')
if any((source/'Contents').rglob('*.storekit')) or (source/'Contents/PlugIns').exists(): parser.error('StoreKit fixtures or test bundles must not ship')
if b'XIAOTIE_COMMERCE_TEST_HOST' in strings: parser.error('Commerce test-host switch present in shipping binary')
if args.output.exists(): parser.error('Use a fresh output directory')
args.output.mkdir(parents=True)
archive=args.output/'小贴.xcarchive'; shutil.copytree(args.archive,archive)
app=archive/'Products/Applications/小贴.app'
shutil.copyfile(args.profile,app/'Contents/embedded.provisionprofile')
signed={
 'com.apple.application-identifier':team+'.'+bundle,'com.apple.developer.team-identifier':team,
 'com.apple.security.app-sandbox':True,'com.apple.security.network.client':True,
 'com.apple.security.files.user-selected.read-write':True,'com.apple.security.files.bookmarks.app-scope':True,
 'com.apple.developer.icloud-container-identifiers':[container],'com.apple.developer.icloud-services':['CloudKit'],
 'com.apple.developer.icloud-container-environment':'Production','com.apple.developer.aps-environment':'production',
}
with tempfile.TemporaryDirectory(prefix='xiaotie-store-sign-') as temporary:
 path=Path(temporary)/'entitlements.plist'; path.write_bytes(plistlib.dumps(signed))
 requirement='=designated => anchor apple generic and identifier "'+bundle+'" and certificate leaf[subject.OU] = "'+team+'"'
 subprocess.run(['codesign','--force','--options','runtime','--timestamp','--sign',args.identity,'--requirements',requirement,'--entitlements',str(path),str(app)],check=True)
subprocess.run(['codesign','--verify','--strict',str(app)],check=True)
details=subprocess.check_output(['codesign','-d','--verbose=4',str(app)],stderr=subprocess.STDOUT,text=True)
authority=next((s.split('=',1)[1] for s in details.splitlines() if s.startswith('Authority=')),None)
if not authority or not (authority.startswith('Apple Distribution:') or authority.startswith('3rd Party Mac Developer Application:')): raise RuntimeError('The app was not signed with a store application certificate')
archive_info=archive/'Info.plist'; values=plistlib.loads(archive_info.read_bytes())
values.setdefault('ApplicationProperties',{}).update({'SigningIdentity':authority,'Team':team})
archive_info.write_bytes(plistlib.dumps(values))
package=args.output/('小贴-'+info['CFBundleShortVersionString']+'.pkg')
subprocess.run(['productbuild','--component',str(app),'/Applications','--sign',args.installer_identity,'--timestamp',str(package)],check=True)
signature=subprocess.check_output(['pkgutil','--check-signature',str(package)],stderr=subprocess.STDOUT,text=True)
if team not in signature or 'Mac Developer Installer' not in signature: raise RuntimeError('Installer signature must belong to the same Apple team')
(args.output/'package-signature.txt').write_text(signature)
print('Distribution archive and package signed locally; Apple upload validation has not been performed:',package)
