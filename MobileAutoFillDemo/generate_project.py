#!/usr/bin/env python3
"""Generate the isolated iPhone input demo: app, AutoFill and bilingual keyboard."""
from pathlib import Path
import hashlib
import json
import plistlib
import shutil

ROOT = Path(__file__).resolve().parent
TEAM = 'DWC76J37VD'
APP_ID = 'dev.xiaotie.autofilldemo'
EXTENSION_ID = APP_ID + '.provider'
KEYBOARD_ID = APP_ID + '.keyboard'
APP_GROUP = 'group.' + APP_ID
VERSION = '0.4.0'
BUILD = '6'
TARGETS = ['app', 'extension', 'keyboard']
ENGINE_CONFIG = ROOT / 'Keyboard/Engine/integration.json'
engine = json.loads(ENGINE_CONFIG.read_text()) if ENGINE_CONFIG.exists() else {}

def write_plist(path, values):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(plistlib.dumps(values, sort_keys=False))

common_info = {
    'CFBundleDevelopmentRegion': 'zh_CN',
    'CFBundleExecutable': '$(EXECUTABLE_NAME)',
    'CFBundleIdentifier': '$(PRODUCT_BUNDLE_IDENTIFIER)',
    'CFBundleInfoDictionaryVersion': '6.0',
    'CFBundleShortVersionString': '$(MARKETING_VERSION)',
    'CFBundleVersion': '$(CURRENT_PROJECT_VERSION)',
}
write_plist(ROOT / 'App/Info.plist', dict(common_info,
    CFBundleDisplayName='小贴输入法演示', CFBundleName='小贴填充演示', CFBundlePackageType='APPL',
    LSRequiresIPhoneOS=True,
    UIFileSharingEnabled=True, LSSupportsOpeningDocumentsInPlace=True,
    MobileCloudKitEnabled=True, CloudKitContainerIdentifier='iCloud.dev.clipdeck.local',
    CloudKitEnvironment='Development', MobileCloudKitZone='XiaotieSync-v2',
    UIApplicationSceneManifest={'UIApplicationSupportsMultipleScenes': False},
    UILaunchScreen={}, UISupportedInterfaceOrientations=['UIInterfaceOrientationPortrait']))
write_plist(ROOT / 'Extension/Info.plist', dict(common_info,
    CFBundleDisplayName='小贴填充演示', CFBundleName='小贴文字', CFBundlePackageType='XPC!',
    NSExtension={
        'NSExtensionPointIdentifier': 'com.apple.authentication-services-credential-provider-ui',
        'NSExtensionPrincipalClass': '$(PRODUCT_MODULE_NAME).CredentialProviderViewController',
        'NSExtensionAttributes': {'ASCredentialProviderExtensionCapabilities': {
            'ProvidesPasswords': False, 'ProvidesPasskeys': False,
            'ProvidesOneTimeCodes': False, 'ProvidesTextToInsert': True,
        }},
    }))
write_plist(ROOT / 'Keyboard/Info.plist', dict(common_info,
    CFBundleDisplayName='小贴', CFBundleName='小贴中英文键盘', CFBundlePackageType='XPC!',
    NSExtension={
        'NSExtensionPointIdentifier': 'com.apple.keyboard-service',
        'NSExtensionPrincipalClass': '$(PRODUCT_MODULE_NAME).KeyboardViewController',
        'NSExtensionAttributes': {'IsASCIICapable': True, 'PrimaryLanguage': 'zh-Hans',
                                  'PrefersRightToLeft': False, 'RequestsOpenAccess': False},
    }))
shared_entitlements = {'com.apple.security.application-groups': [APP_GROUP]}
autofill_entitlements = {'com.apple.developer.authentication-services.autofill-credential-provider': True}
write_plist(ROOT / 'App/App.entitlements', dict(shared_entitlements, **autofill_entitlements, **{
    'com.apple.developer.icloud-container-identifiers': ['iCloud.dev.clipdeck.local'],
    'com.apple.developer.icloud-services': ['CloudKit'],
    'com.apple.developer.icloud-container-environment': 'Development',
}))
write_plist(ROOT / 'Extension/Provider.entitlements', dict(shared_entitlements, **autofill_entitlements))
write_plist(ROOT / 'Keyboard/Keyboard.entitlements', shared_entitlements)

assets = ROOT / 'App/Assets.xcassets'
icons = assets / 'AppIcon.appiconset'
icons.mkdir(parents=True, exist_ok=True)
(assets / 'Contents.json').write_text(json.dumps({'info': {'author': 'xcode', 'version': 1}}, indent=2) + '\n')
icon_source = ROOT.parent / 'Assets/AppIcon-preview.png'
if icon_source.is_file():
    shutil.copy2(icon_source, icons / 'AppIcon.png')
elif not (icons / 'AppIcon.png').is_file():
    raise SystemExit('The standalone demo requires App/Assets.xcassets/AppIcon.appiconset/AppIcon.png')
(icons / 'Contents.json').write_text(json.dumps({
    'images': [{'filename': 'AppIcon.png', 'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'}],
    'info': {'author': 'xcode', 'version': 1}}, indent=2) + '\n')

objects = []
def uid(key): return hashlib.sha256(('mobile-autofill:' + key).encode()).hexdigest()[:24].upper()
def add(key, body): objects.append(f'\t\t{uid(key)} = {{ {body} }};')
def refs(keys): return ', '.join(uid(k) for k in keys) + ','
def q(value): return json.dumps(str(value), ensure_ascii=False)

def source_files(folder, suffixes=('.swift',)):
    return sorted(str(p.relative_to(ROOT)) for p in (ROOT / folder).rglob('*')
                  if p.is_file() and p.suffix in suffixes and 'Vendor' not in p.parts and 'Resources' not in p.parts)
shared_sources = source_files('Shared')
sources = {'app': source_files('App') + shared_sources,
           'extension': source_files('Extension') + shared_sources,
           'keyboard': source_files('Keyboard', ('.swift', '.m', '.mm', '.c', '.cpp')) +
                       [p for p in shared_sources if Path(p).name != 'DemoComponents.swift']}
metadata_files = ['App/Info.plist', 'Extension/Info.plist', 'Keyboard/Info.plist',
                  'App/App.entitlements', 'Extension/Provider.entitlements', 'Keyboard/Keyboard.entitlements']
for source in sorted(set(sum(sources.values(), []))):
    filetype = {'.swift': 'sourcecode.swift', '.m': 'sourcecode.c.objc', '.mm': 'sourcecode.cpp.objcpp',
                '.c': 'sourcecode.c.c', '.cpp': 'sourcecode.cpp.cpp'}[Path(source).suffix]
    add('file:' + source, f'isa = PBXFileReference; lastKnownFileType = {filetype}; path = {q(source)}; sourceTree = "<group>";')
for name in metadata_files:
    add('file:' + name, f'isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = {q(name)}; sourceTree = "<group>";')
add('assets', 'isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = App/Assets.xcassets; sourceTree = "<group>";')
add('assetBuild', f'isa = PBXBuildFile; fileRef = {uid("assets")};')
add('appProduct', 'isa = PBXFileReference; explicitFileType = wrapper.application; path = "小贴填充演示.app"; sourceTree = BUILT_PRODUCTS_DIR; includeInIndex = 0;')
add('extensionProduct', 'isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; path = XiaotieTextProvider.appex; sourceTree = BUILT_PRODUCTS_DIR; includeInIndex = 0;')
add('keyboardProduct', 'isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; path = XiaotieKeyboard.appex; sourceTree = BUILT_PRODUCTS_DIR; includeInIndex = 0;')
for target, name in [('extension', 'XiaotieTextProvider'), ('keyboard', 'XiaotieKeyboard')]:
    add('embed:' + target, f'isa = PBXBuildFile; fileRef = {uid(target + "Product")}; settings = {{ ATTRIBUTES = (RemoveHeadersOnCopy,); }};')
    add(target + 'Proxy', f'isa = PBXContainerItemProxy; containerPortal = {uid("project")}; proxyType = 1; remoteGlobalIDString = {uid(target + "Target")}; remoteInfo = {name};')
    add(target + 'Dependency', f'isa = PBXTargetDependency; target = {uid(target + "Target")}; targetProxy = {uid(target + "Proxy")};')
add('embedPhase', f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = ({refs(["embed:extension", "embed:keyboard"])}); name = "Embed App Extensions"; runOnlyForDeploymentPostprocessing = 0;')

keyboard_frameworks = []
for index, path in enumerate(engine.get('frameworks', []) + engine.get('libraries', [])):
    key = 'engine-link:' + str(index)
    kind = 'wrapper.xcframework' if path.endswith('.xcframework') else 'archive.ar'
    add(key, f'isa = PBXFileReference; lastKnownFileType = {kind}; path = {q(path)}; sourceTree = "<group>";')
    add(key + ':build', f'isa = PBXBuildFile; fileRef = {uid(key)};')
    keyboard_frameworks.append(key)
keyboard_resources = []
for index, path in enumerate(engine.get('resourceDirectories', [])):
    key = 'engine-resource:' + str(index)
    add(key, f'isa = PBXFileReference; lastKnownFileType = folder; path = {q(path)}; sourceTree = "<group>";')
    add(key + ':build', f'isa = PBXBuildFile; fileRef = {uid(key)};')
    keyboard_resources.append(key)

for target in TARGETS:
    build_refs = []
    for source in sources[target]:
        key = target + 'build:' + source
        add(key, f'isa = PBXBuildFile; fileRef = {uid("file:" + source)};')
        build_refs.append(key)
    add(target + 'Sources', f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({refs(build_refs)}); runOnlyForDeploymentPostprocessing = 0;')
    framework_refs = [key + ':build' for key in keyboard_frameworks] if target == 'keyboard' else []
    framework_list = refs(framework_refs) if framework_refs else ''
    add(target + 'Frameworks', f'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ({framework_list}); runOnlyForDeploymentPostprocessing = 0;')
    resource_refs = [uid('assetBuild')] if target == 'app' else []
    if target == 'keyboard': resource_refs += [uid(key + ':build') for key in keyboard_resources]
    resource_list = ', '.join(resource_refs) + (',' if resource_refs else '')
    add(target + 'Resources', f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({resource_list}); runOnlyForDeploymentPostprocessing = 0;')
    for configuration in ['Debug', 'Release']:
        values = {
            'PRODUCT_BUNDLE_IDENTIFIER': {'app': APP_ID, 'extension': EXTENSION_ID, 'keyboard': KEYBOARD_ID}[target],
            'PRODUCT_NAME': {'app': '小贴填充演示', 'extension': 'XiaotieTextProvider', 'keyboard': 'XiaotieKeyboard'}[target],
            'PRODUCT_MODULE_NAME': {'app': 'XiaotieFillDemo', 'extension': 'XiaotieTextProvider', 'keyboard': 'XiaotieKeyboard'}[target],
            'INFOPLIST_FILE': {'app': 'App/Info.plist', 'extension': 'Extension/Info.plist', 'keyboard': 'Keyboard/Info.plist'}[target],
            'CODE_SIGN_ENTITLEMENTS': {'app': 'App/App.entitlements', 'extension': 'Extension/Provider.entitlements', 'keyboard': 'Keyboard/Keyboard.entitlements'}[target],
            'CODE_SIGN_STYLE': 'Automatic', 'DEVELOPMENT_TEAM': TEAM,
            'IPHONEOS_DEPLOYMENT_TARGET': '18.0', 'SWIFT_VERSION': '5.0',
            'SUPPORTED_PLATFORMS': 'iphoneos iphonesimulator', 'TARGETED_DEVICE_FAMILY': '1,2',
            'CURRENT_PROJECT_VERSION': BUILD, 'MARKETING_VERSION': VERSION,
            'GENERATE_INFOPLIST_FILE': 'NO', 'ENABLE_PREVIEWS': 'NO',
            'APPLICATION_EXTENSION_API_ONLY': 'NO' if target == 'app' else 'YES',
            'SKIP_INSTALL': 'NO' if target == 'app' else 'YES',
            'LD_RUNPATH_SEARCH_PATHS': '$(inherited) @executable_path/Frameworks' + (' @executable_path/../../Frameworks' if target != 'app' else ''),
            'SWIFT_OPTIMIZATION_LEVEL': '-Onone' if configuration == 'Debug' else '-O',
            'DEBUG_INFORMATION_FORMAT': 'dwarf-with-dsym',
        }
        if target == 'app': values['ASSETCATALOG_COMPILER_APPICON_NAME'] = 'AppIcon'
        if target == 'keyboard':
            values['CLANG_CXX_LANGUAGE_STANDARD'] = 'c++17'
            values['HEADER_SEARCH_PATHS'] = '$(inherited) ' + ' '.join('"$(SRCROOT)/' + p + '"' for p in engine.get('includePaths', []))
            library_directories = list(dict.fromkeys(engine.get('libraryPaths', []) +
                                       [str(Path(p).parent) for p in engine.get('libraries', [])]))
            values['LIBRARY_SEARCH_PATHS'] = '$(inherited) ' + ' '.join('"$(SRCROOT)/' + p + '"' for p in library_directories)
            values['OTHER_LDFLAGS'] = '$(inherited) ' + ' '.join(engine.get('linkerFlags', []))
            if engine.get('bridgingHeader'): values['SWIFT_OBJC_BRIDGING_HEADER'] = engine['bridgingHeader']
        settings = ' '.join(f'{key} = {q(value)};' for key, value in values.items())
        add(target + configuration, f'isa = XCBuildConfiguration; buildSettings = {{ {settings} }}; name = {configuration};')
    add(target + 'Configs', f'isa = XCConfigurationList; buildConfigurations = ({refs([target + "Debug", target + "Release"])}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Debug;')

for configuration in ['Debug', 'Release']:
    add('project' + configuration, f'isa = XCBuildConfiguration; buildSettings = {{ CLANG_ENABLE_MODULES = YES; SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 18.0; ENABLE_USER_SCRIPT_SANDBOXING = YES; }}; name = {configuration};')
add('projectConfigs', f'isa = XCConfigurationList; buildConfigurations = ({refs(["projectDebug", "projectRelease"])}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Debug;')

file_keys = ['file:' + s for s in sorted(set(sum(sources.values(), [])))]
file_keys += ['file:' + name for name in metadata_files]
add('products', f'isa = PBXGroup; children = ({refs(["appProduct", "extensionProduct", "keyboardProduct"])}); name = Products; sourceTree = "<group>";')
add('mainGroup', f'isa = PBXGroup; children = ({refs(file_keys + ["assets", "products"] + keyboard_frameworks + keyboard_resources)}); sourceTree = "<group>";')
for target, product_type, name in [('app', 'com.apple.product-type.application', 'MobileAutoFillDemo'), ('extension', 'com.apple.product-type.app-extension', 'XiaotieTextProvider'), ('keyboard', 'com.apple.product-type.app-extension', 'XiaotieKeyboard')]:
    phases = [target + 'Sources', target + 'Frameworks', target + 'Resources'] + (['embedPhase'] if target == 'app' else [])
    dependencies = [uid('extensionDependency'), uid('keyboardDependency')] if target == 'app' else []
    dep_list = ', '.join(dependencies) + (',' if dependencies else '')
    add(target + 'Target', f'isa = PBXNativeTarget; buildConfigurationList = {uid(target + "Configs")}; buildPhases = ({refs(phases)}); buildRules = (); dependencies = ({dep_list}); name = {name}; productName = {name}; productReference = {uid(target + "Product")}; productType = {q(product_type)};')
attrs = ''
for target in TARGETS:
    capabilities = 'com.apple.ApplicationGroups.iOS = { enabled = 1; };'
    if target != 'keyboard': capabilities += ' com.apple.AutoFillCredentialProvider = { enabled = 1; };'
    if target == 'app': capabilities += ' com.apple.iCloud = { enabled = 1; };'
    attrs += f'{uid(target + "Target")} = {{ CreatedOnToolsVersion = 26.0; DevelopmentTeam = {TEAM}; ProvisioningStyle = Automatic; SystemCapabilities = {{ {capabilities} }}; }}; '
add('project', f'isa = PBXProject; attributes = {{ LastUpgradeCheck = 2600; TargetAttributes = {{ {attrs} }}; }}; buildConfigurationList = {uid("projectConfigs")}; compatibilityVersion = "Xcode 14.0"; developmentRegion = "zh-Hans"; knownRegions = ("zh-Hans", en, Base,); mainGroup = {uid("mainGroup")}; productRefGroup = {uid("products")}; projectDirPath = ""; projectRoot = ""; targets = ({refs(["appTarget", "extensionTarget", "keyboardTarget"])});')
project = ROOT / 'MobileAutoFillDemo.xcodeproj'
project.mkdir(exist_ok=True)
(project / 'project.pbxproj').write_text('// !$*UTF8*$!\n{\n archiveVersion = 1;\n classes = {};\n objectVersion = 56;\n objects = {\n' + '\n'.join(objects) + f'\n }};\n rootObject = {uid("project")};\n}}\n')
schemes = project / 'xcshareddata/xcschemes'
schemes.mkdir(parents=True, exist_ok=True)
buildable = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid("appTarget")}" BuildableName="小贴填充演示.app" BlueprintName="MobileAutoFillDemo" ReferencedContainer="container:MobileAutoFillDemo.xcodeproj"/>'
(schemes / 'MobileAutoFillDemo.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.3">
 <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{buildable}</BuildActionEntry></BuildActionEntries></BuildAction>
 <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{buildable}</BuildableProductRunnable></LaunchAction>
 <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{buildable}</BuildableProductRunnable></ProfileAction>
 <AnalyzeAction buildConfiguration="Debug"/>
 <ArchiveAction buildConfiguration="Debug" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
print('Generated isolated iPhone demo with app, AutoFill and bilingual keyboard targets')
