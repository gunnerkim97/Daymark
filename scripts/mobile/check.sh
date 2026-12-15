#!/bin/bash
# Compile both iPhone and iPad. This needs no account, simulator boot or device.
set -euo pipefail
cd "$(dirname "$0")/../.."
developer="${DEVELOPER_DIR:-$(xcode-select -p)}"
if [[ -d "$developer/Contents/Developer" ]]; then developer="$developer/Contents/Developer"; fi
if [[ ! -d "$developer/Platforms/iPhoneOS.platform" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    developer=/Applications/Xcode.app/Contents/Developer
fi
if [[ ! -d "$developer/Platforms/iPhoneOS.platform" ]]; then
    echo "Select full Xcode with iOS support using DEVELOPER_DIR." >&2
    exit 1
fi
export DEVELOPER_DIR="$developer"
python3 -B scripts/mobile/project.py --check
plutil -lint Mobile/Info.plist Mobile/Daymark.xcodeproj/project.pbxproj
dd="${DAYMARK_MOBILE_BUILD:-$PWD/.build/mobile-check}"
build=(-project Mobile/Daymark.xcodeproj -scheme Daymark -jobs "${JOBS:-2}" -derivedDataPath "$dd")
xcodebuild "${build[@]}" -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild "${build[@]}" -configuration Debug -destination 'generic/platform=iOS Simulator' ONLY_ACTIVE_ARCH=YES ARCHS="$(uname -m)" build-for-testing
python3 - "$dd/Build/Products" <<'PY'
import pathlib
import plistlib
import sys
license_bytes = pathlib.Path("LICENSE").read_bytes()
for flavor in ("Release-iphoneos", "Debug-iphonesimulator"):
    root = pathlib.Path(sys.argv[1]) / flavor / "Daymark.app"
    info = plistlib.loads((root / "Info.plist").read_bytes())
    assert set(info["UIDeviceFamily"]) == {1, 2}, flavor
    assert info["NSBonjourServices"] == ["_daymark-sync._tcp"] and info["NSLocalNetworkUsageDescription"]
    assert info["CFBundleIdentifier"] == "app.daymark.mobile"
    assert (root / info["CFBundleExecutable"]).is_file()
    assert (root / "Assets.car").is_file()
    assert (root / "LICENSE").read_bytes() == license_bytes, f"{flavor} license differs from LICENSE"
    if flavor.startswith("Release"):
        binary = (root / info["CFBundleExecutable"]).read_bytes()
        for flag in (b"DAYMARK_MOBILE_CHECKS", b"DAYMARK_MOBILE_PREVIEW", b"DAYMARK_MOBILE_PEER_TRIAL"):
            assert flag not in binary, flag
    print(f"Checked {flavor} for iPhone and iPad")
PY
