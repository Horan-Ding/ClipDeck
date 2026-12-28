#!/usr/bin/env python3
"""Generate a dependency-free native Xcode app project from the Swift sources."""
from pathlib import Path
import hashlib

ROOT = Path(__file__).resolve().parent.parent
def uid(value):
    return hashlib.sha256(value.encode()).hexdigest()[:24].upper()

objects = []
def add(key, body):
    objects.append(f"\t\t{uid(key)} = {{ {body} }};")
def ref(key):
    return uid(key)

sources = sorted((ROOT / "Sources/ClipDeck").glob("*.swift"))
for path in sources:
    key = path.name
    add("file:" + key, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "{key}"; sourceTree = "<group>";')
    add("build:" + key, f'isa = PBXBuildFile; fileRef = {ref("file:" + key)};')

configs = ["Info.plist", "Project.xcconfig", "ClipDeck.entitlements", "Local.example.xcconfig", "SandboxCandidate.xcconfig", "SandboxCandidate.entitlements", "SandboxCloudCandidate.xcconfig", "SandboxCloudCandidate.entitlements"]
configs += ["AppStore.xcconfig", "AppStoreInfo.plist", "AppStore.entitlements", "PrivacyInfo.xcprivacy", "SandboxProductionCandidate.xcconfig", "CommerceCandidate.xcconfig", "Xiaotie.storekit"]
for filename in configs:
    filetype = "text.xcconfig" if filename.endswith("xcconfig") else "text" if filename.endswith("storekit") else "text.plist.xml"
    add("config:" + filename, f'isa = PBXFileReference; lastKnownFileType = {filetype}; path = "{filename}"; sourceTree = "<group>";')
add("icon", 'isa = PBXFileReference; lastKnownFileType = image.icns; path = Assets/AppIcon.icns; sourceTree = "<group>";')
add("iconBuild", f'isa = PBXBuildFile; fileRef = {ref("icon")};')
add("privacyBuild", f'isa = PBXBuildFile; fileRef = {ref("config:PrivacyInfo.xcprivacy")};')
add("l10n:en:Localizable", 'isa = PBXFileReference; lastKnownFileType = text.plist.strings; name = en; path = Resources/en.lproj/Localizable.strings; sourceTree = "<group>";')
add("l10n:en:InfoPlist", 'isa = PBXFileReference; lastKnownFileType = text.plist.strings; name = en; path = Resources/en.lproj/InfoPlist.strings; sourceTree = "<group>";')
add("l10n:zh:InfoPlist", 'isa = PBXFileReference; lastKnownFileType = text.plist.strings; name = "zh-Hans"; path = "Resources/zh-Hans.lproj/InfoPlist.strings"; sourceTree = "<group>";')
add("l10nGroup:Localizable", f'isa = PBXVariantGroup; children = ({ref("l10n:en:Localizable")},); name = Localizable.strings; sourceTree = "<group>";')
add("l10nGroup:InfoPlist", f'isa = PBXVariantGroup; children = ({ref("l10n:en:InfoPlist")}, {ref("l10n:zh:InfoPlist")},); name = InfoPlist.strings; sourceTree = "<group>";')
add("l10nBuild:Localizable", f'isa = PBXBuildFile; fileRef = {ref("l10nGroup:Localizable")};')
add("l10nBuild:InfoPlist", f'isa = PBXBuildFile; fileRef = {ref("l10nGroup:InfoPlist")};')
add("product", 'isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = "小贴.app"; sourceTree = BUILT_PRODUCTS_DIR;')
add("sourceGroup", f'isa = PBXGroup; children = ({", ".join(ref("file:" + p.name) for p in sources)},); path = Sources/ClipDeck; sourceTree = "<group>";')
add("configGroup", f'isa = PBXGroup; children = ({", ".join(ref("config:" + p) for p in configs)},); path = Configuration; sourceTree = "<group>";')
add("products", f'isa = PBXGroup; children = ({ref("product")}, {ref("commerceTestProduct")},); name = Products; sourceTree = "<group>";')
add("rootGroup", f'isa = PBXGroup; children = ({ref("sourceGroup")}, {ref("configGroup")}, {ref("products")}, {ref("commerceTestSource")}, {ref("icon")}, {ref("l10nGroup:Localizable")}, {ref("l10nGroup:InfoPlist")},); sourceTree = "<group>";')
add("sources", f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({", ".join(ref("build:" + p.name) for p in sources)},); runOnlyForDeploymentPostprocessing = 0;')
add("frameworks", 'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')
add("resources", f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({ref("iconBuild")}, {ref("privacyBuild")}, {ref("l10nBuild:Localizable")}, {ref("l10nBuild:InfoPlist")},); runOnlyForDeploymentPostprocessing = 0;')
for scope in ["project", "target"]:
    for name in ["Debug", "Release", "SandboxCandidate", "SandboxCloudCandidate", "SandboxProductionCandidate", "CommerceCandidate", "AppStore"]:
        settings = 'CLANG_ENABLE_MODULES = YES; SDKROOT = macosx;'
        if scope == "target":
            settings = 'SWIFT_OPTIMIZATION_LEVEL = "-Onone";' if name == "Debug" else 'SWIFT_OPTIMIZATION_LEVEL = "-O";'
            settings += ' SUPPORTED_PLATFORMS = macosx;'
        config_file = name + ".xcconfig" if name in ["SandboxCandidate", "SandboxCloudCandidate", "SandboxProductionCandidate", "CommerceCandidate", "AppStore"] else "Project.xcconfig"
        base = f'baseConfigurationReference = {ref("config:" + config_file)};' if scope == "target" else ""
        add(scope + name, f'isa = XCBuildConfiguration; {base} buildSettings = {{ {settings} }}; name = {name};')
    config_refs = ", ".join(ref(scope + name) for name in ["Debug", "Release", "SandboxCandidate", "SandboxCloudCandidate", "SandboxProductionCandidate", "CommerceCandidate", "AppStore"])
    add(scope + "Configs", f'isa = XCConfigurationList; buildConfigurations = ({config_refs},); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
add("target", f'isa = PBXNativeTarget; buildConfigurationList = {ref("targetConfigs")}; buildPhases = ({ref("sources")}, {ref("frameworks")}, {ref("resources")},); buildRules = (); dependencies = (); name = ClipDeck; productName = "小贴"; productReference = {ref("product")}; productType = "com.apple.product-type.application";')
# A hosted unit test bundle is needed for Apple's local StoreKit test service.
add("commerceTestSource", 'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Tests/ClipDeckTests/StoreKitAdapterTests.swift; sourceTree = "<group>";')
add("commerceTestBuild", f'isa = PBXBuildFile; fileRef = {ref("commerceTestSource")};')
add("commerceTestProduct", 'isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = CommerceStoreKitTests.xctest; sourceTree = BUILT_PRODUCTS_DIR;')
add("commerceTestSources", f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({ref("commerceTestBuild")},); runOnlyForDeploymentPostprocessing = 0;')
add("commerceTestResources", 'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')
add("commerceTestFrameworks", 'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')
add("commerceTestProxy", f'isa = PBXContainerItemProxy; containerPortal = {ref("project")}; proxyType = 1; remoteGlobalIDString = {ref("target")}; remoteInfo = ClipDeck;')
add("commerceTestDependency", f'isa = PBXTargetDependency; target = {ref("target")}; targetProxy = {ref("commerceTestProxy")};')
add("commerceTestConfig", 'isa = XCBuildConfiguration; buildSettings = { PRODUCT_NAME = CommerceStoreKitTests; PRODUCT_BUNDLE_IDENTIFIER = dev.clipdeck.commerce.tests; SWIFT_VERSION = 5.0; MACOSX_DEPLOYMENT_TARGET = 14.0; GENERATE_INFOPLIST_FILE = YES; TEST_HOST = "$(BUILT_PRODUCTS_DIR)/小贴购买验证.app/Contents/MacOS/ClipDeck"; BUNDLE_LOADER = "$(TEST_HOST)"; ENABLE_TESTING_SEARCH_PATHS = YES; CODE_SIGN_STYLE = Manual; }; name = CommerceCandidate;')
add("commerceTestConfigs", f'isa = XCConfigurationList; buildConfigurations = ({ref("commerceTestConfig")},); defaultConfigurationIsVisible = 0; defaultConfigurationName = CommerceCandidate;')
add("commerceTestTarget", f'isa = PBXNativeTarget; buildConfigurationList = {ref("commerceTestConfigs")}; buildPhases = ({ref("commerceTestSources")}, {ref("commerceTestFrameworks")}, {ref("commerceTestResources")},); buildRules = (); dependencies = ({ref("commerceTestDependency")},); name = CommerceStoreKitTests; productName = CommerceStoreKitTests; productReference = {ref("commerceTestProduct")}; productType = "com.apple.product-type.bundle.unit-test";')
add("project", f'isa = PBXProject; attributes = {{ LastUpgradeCheck = 1600; TargetAttributes = {{ {ref("target")} = {{ CreatedOnToolsVersion = 16.0; SystemCapabilities = {{ com.apple.iCloud = {{ enabled = 1; }}; com.apple.Push = {{ enabled = 1; }}; }}; }}; }}; }}; buildConfigurationList = {ref("projectConfigs")}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base, "zh-Hans",); mainGroup = {ref("rootGroup")}; productRefGroup = {ref("products")}; projectDirPath = ""; projectRoot = ""; targets = ({ref("target")}, {ref("commerceTestTarget")},);')
project = ROOT / "ClipDeck.xcodeproj"
project.mkdir(exist_ok=True)
(project / "project.pbxproj").write_text(
    '// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 56;\n\tobjects = {\n'
    + "\n".join(objects) + f'\n\t}};\n\trootObject = {ref("project")};\n}}\n'
)
scheme_dir = project / "xcshareddata/xcschemes"
scheme_dir.mkdir(parents=True, exist_ok=True)
buildable = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ref("target")}" BuildableName="小贴.app" BlueprintName="ClipDeck" ReferencedContainer="container:ClipDeck.xcodeproj"/>'
(scheme_dir / "ClipDeck.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
 <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{buildable}</BuildActionEntry></BuildActionEntries></BuildAction>
 <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{buildable}</BuildableProductRunnable></LaunchAction>
 <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{buildable}</BuildableProductRunnable></ProfileAction>
 <AnalyzeAction buildConfiguration="Debug"/>
 <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
print("Generated ClipDeck.xcodeproj")
candidate_scheme = (scheme_dir / "ClipDeck.xcscheme").read_text().replace('buildConfiguration="Debug"', 'buildConfiguration="SandboxCandidate"').replace('buildConfiguration="Release"', 'buildConfiguration="SandboxCandidate"').replace('BuildableName="小贴.app"', 'BuildableName="小贴沙盒验证.app"')
(scheme_dir / "SandboxCandidate.xcscheme").write_text(candidate_scheme)
(scheme_dir / "SandboxCloudCandidate.xcscheme").write_text(candidate_scheme.replace('buildConfiguration="SandboxCandidate"', 'buildConfiguration="SandboxCloudCandidate"'))
(scheme_dir / "SandboxProductionCandidate.xcscheme").write_text(candidate_scheme.replace('buildConfiguration="SandboxCandidate"', 'buildConfiguration="SandboxProductionCandidate"'))
(scheme_dir / "AppStore.xcscheme").write_text((scheme_dir / "ClipDeck.xcscheme").read_text().replace('buildConfiguration="Debug"', 'buildConfiguration="AppStore"').replace('buildConfiguration="Release"', 'buildConfiguration="AppStore"'))

commerce_scheme = candidate_scheme.replace('buildConfiguration="SandboxCandidate"', 'buildConfiguration="CommerceCandidate"')
commerce_scheme = commerce_scheme.replace('BuildableName="小贴沙盒验证.app"', 'BuildableName="小贴购买验证.app"')
commerce_scheme = commerce_scheme.replace('</LaunchAction>', '<StoreKitConfigurationFileReference identifier="../../Configuration/Xiaotie.storekit"/></LaunchAction>')
(scheme_dir / "CommerceCandidate.xcscheme").write_text(commerce_scheme)

commerce_test_buildable = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ref("commerceTestTarget")}" BuildableName="CommerceStoreKitTests.xctest" BlueprintName="CommerceStoreKitTests" ReferencedContainer="container:ClipDeck.xcodeproj"/>'
commerce_tests_scheme = commerce_scheme.replace('</BuildActionEntries>', f'<BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{commerce_test_buildable}</BuildActionEntry></BuildActionEntries>')
commerce_tests_scheme = commerce_tests_scheme.replace('</BuildAction>', f'</BuildAction><TestAction buildConfiguration="CommerceCandidate" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="NO"><EnvironmentVariables><EnvironmentVariable key="XIAOTIE_STOREKIT_TESTS" value="1" isEnabled="YES"/><EnvironmentVariable key="XIAOTIE_COMMERCE_TEST_HOST" value="1" isEnabled="YES"/></EnvironmentVariables><Testables><TestableReference skipped="NO">{commerce_test_buildable}</TestableReference></Testables></TestAction>')
(scheme_dir / "CommerceTests.xcscheme").write_text(commerce_tests_scheme)
