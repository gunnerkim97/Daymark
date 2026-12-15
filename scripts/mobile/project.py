"""Create the checked-in universal Xcode project. No third-party generator."""
from pathlib import Path
import hashlib
import json
import sys

mobile = Path(__file__).resolve().parents[2] / "Mobile"
project = mobile / "Daymark.xcodeproj"
objects = {}


def key(name):
    return hashlib.sha256(name.encode()).hexdigest()[:24].upper()


def add(identity, cls, **attrs):
    objects[key(identity)] = dict(isa=cls, **attrs)
    return key(identity)


def group(name, path):
    return add(name, "PBXFileSystemSynchronizedRootGroup", path=path, sourceTree="<group>")


def configurations(name, options):
    configs = []
    for label in ("Debug", "Release"):
        settings = dict(options)
        if name == "project":
            debug = label == "Debug"
            settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG $(inherited)" if debug else "$(inherited)"
            settings["SWIFT_OPTIMIZATION_LEVEL"] = "-Onone" if debug else "-O"
            settings["DEBUG_INFORMATION_FORMAT"] = "dwarf" if debug else "dwarf-with-dsym"
            settings["ONLY_ACTIVE_ARCH"] = "YES" if debug else "NO"
            settings["ENABLE_TESTABILITY"] = "YES" if debug else "NO"
        configs.append(add(name + label, "XCBuildConfiguration", buildSettings=settings, name=label))
    return add(name + "Configs", "XCConfigurationList", buildConfigurations=configs,
               defaultConfigurationIsVisible=0, defaultConfigurationName="Release")


def encode(value, indent=""):
    if isinstance(value, dict):
        return "{\n" + "".join(indent + "\t" + str(k) + " = " + encode(v, indent + "\t") + ";\n"
                                 for k, v in value.items()) + indent + "}"
    if isinstance(value, list):
        return "(" + ", ".join(encode(v) for v in value) + ")"
    return json.dumps(value)


refs = []
build = []
for basename in sorted((mobile / "Core.sources").read_text().split()):
    filename = basename + ".swift"
    assert (mobile.parent / "Sources/DaymarkCore" / filename).is_file()
    ref = add(filename, "PBXFileReference", lastKnownFileType="sourcecode.swift", path=filename, sourceTree="<group>")
    refs.append(ref)
    build.append(add("compile-" + filename, "PBXBuildFile", fileRef=ref))
core = add("core", "PBXGroup", name="Shared models", path="../Sources/DaymarkCore", children=refs, sourceTree="<group>")
directories = [group("ui", "Daymark"), group("sync", "../Sources/DaymarkSync"),
               group("controls", "../Sources/Daymark/DeviceSync")]
test_files = group("uiTestFiles", "DaymarkUITests")
product = add("app", "PBXFileReference", explicitFileType="wrapper.application", includeInIndex=0,
              path="Daymark.app", sourceTree="BUILT_PRODUCTS_DIR")
test_product = add("uiTestProduct", "PBXFileReference", explicitFileType="wrapper.cfbundle", includeInIndex=0,
                   path="DaymarkUITests.xctest", sourceTree="BUILT_PRODUCTS_DIR")
products = add("products", "PBXGroup", children=[product, test_product], name="Products", sourceTree="<group>")
info = add("info", "PBXFileReference", lastKnownFileType="text.plist.xml", path="Info.plist", sourceTree="<group>")
license_ref = add("license", "PBXFileReference", lastKnownFileType="text", name="LICENSE",
                  path="../LICENSE", sourceTree="<group>")
license_resource = add("bundle-license", "PBXBuildFile", fileRef=license_ref)
main = add("main", "PBXGroup", children=directories + [core, info, license_ref, test_files, products], sourceTree="<group>")


def phases(prefix, sources, resources):
    return [add(prefix + name, "PBX" + name + "BuildPhase", buildActionMask=2147483647, files=files,
                runOnlyForDeploymentPostprocessing=0)
            for name, files in (("Sources", sources), ("Frameworks", []), ("Resources", resources))]


target = add("target", "PBXNativeTarget", name="Daymark", productName="Daymark", productReference=product,
             productType="com.apple.product-type.application", buildPhases=phases("", build, [license_resource]),
             dependencies=[], buildRules=[],
             fileSystemSynchronizedGroups=directories, packageProductDependencies=[],
             buildConfigurationList=configurations("target", dict(
                 ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon", ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME="AccentColor",
                 CODE_SIGN_STYLE="Automatic", CURRENT_PROJECT_VERSION=1, MARKETING_VERSION="1.0.0",
                 GENERATE_INFOPLIST_FILE="NO", INFOPLIST_FILE="Info.plist", PRODUCT_BUNDLE_IDENTIFIER="app.daymark.mobile",
                 PRODUCT_NAME="Daymark", SUPPORTED_PLATFORMS="iphoneos iphonesimulator",
                 SUPPORTS_MACCATALYST="NO", TARGETED_DEVICE_FAMILY="1,2", SWIFT_VERSION="5.0",
                 OTHER_LDFLAGS=["$(inherited)", "-lsqlite3"])))
proxy = add("uiTestProxy", "PBXContainerItemProxy", containerPortal=key("project"), proxyType=1,
            remoteGlobalIDString=target, remoteInfo="Daymark")
dependency = add("uiTestApp", "PBXTargetDependency", target=target, targetProxy=proxy)
tests = add("uiTests", "PBXNativeTarget", name="DaymarkUITests", productName="DaymarkUITests",
            productReference=test_product, productType="com.apple.product-type.bundle.ui-testing",
            buildPhases=phases("uiTest", [], []), dependencies=[dependency], buildRules=[],
            fileSystemSynchronizedGroups=[test_files], packageProductDependencies=[],
            buildConfigurationList=configurations("uiTests", dict(
                CODE_SIGN_STYLE="Automatic", GENERATE_INFOPLIST_FILE="YES", SKIP_INSTALL="YES",
                PRODUCT_BUNDLE_IDENTIFIER="app.daymark.mobile.uitests", PRODUCT_NAME="$(TARGET_NAME)",
                SUPPORTED_PLATFORMS="iphoneos iphonesimulator", TARGETED_DEVICE_FAMILY="1,2",
                TEST_TARGET_NAME="Daymark", SWIFT_VERSION="5.0")))
root = add("project", "PBXProject", attributes={"BuildIndependentTargetsInParallel": "YES",
                                               "TargetAttributes": {tests: {"TestTargetID": target}}},
           buildConfigurationList=configurations("project", dict(
               CLANG_ENABLE_MODULES="YES", CLANG_ENABLE_OBJC_ARC="YES", SDKROOT="iphoneos",
               IPHONEOS_DEPLOYMENT_TARGET="17.0", ENABLE_USER_SCRIPT_SANDBOXING="YES")),
           developmentRegion="en", knownRegions=["en", "Base"], hasScannedForEncodings=0,
           mainGroup=main, productRefGroup=products, preferredProjectObjectVersion=77,
           projectDirPath="", projectRoot="", targets=[target, tests])
text = "// !$*UTF8*$!\n" + encode(dict(archiveVersion=1, classes={}, objectVersion=77, objects=objects, rootObject=root)) + "\n"
scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
    <BuildActionEntries>
      <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
        <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="Daymark.app" BlueprintName="Daymark" ReferencedContainer="container:Daymark.xcodeproj"/>
      </BuildActionEntry>
      <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="NO">
        <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{tests}" BuildableName="DaymarkUITests.xctest" BlueprintName="DaymarkUITests" ReferencedContainer="container:Daymark.xcodeproj"/>
      </BuildActionEntry>
    </BuildActionEntries>
  </BuildAction>
  <TestAction buildConfiguration="Debug">
    <Testables>
      <TestableReference skipped="NO" parallelizable="NO">
        <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{tests}" BuildableName="DaymarkUITests.xctest" BlueprintName="DaymarkUITests" ReferencedContainer="container:Daymark.xcodeproj"/>
      </TestableReference>
    </Testables>
  </TestAction>
  <LaunchAction buildConfiguration="Debug" useCustomWorkingDirectory="NO" launchStyle="0" allowLocationSimulation="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">
      <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="Daymark.app" BlueprintName="Daymark" ReferencedContainer="container:Daymark.xcodeproj"/>
    </BuildableProductRunnable>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release"/>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
'''
for name, body in [("project.pbxproj", text), ("xcshareddata/xcschemes/Daymark.xcscheme", scheme)]:
    dest = project / name
    if "--check" in sys.argv:
        if dest.read_text() != body:
            raise SystemExit(f"Regenerate {dest} with scripts/mobile/project.py")
    else:
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(body)
