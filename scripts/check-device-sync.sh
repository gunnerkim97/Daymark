#!/bin/bash
# Standalone, offline sync checks. Only ephemeral databases and 127.0.0.1 sockets.
set -euo pipefail
cd "$(dirname "$0")/.."

# Respect a selected full Xcode. With Command Line Tools active, override just
# this process and its children so neither xcode-select nor the user's shell changes.
developer="${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null || true)}"
if [[ -d "$developer/Contents/Developer" ]]; then developer="$developer/Contents/Developer"; fi
if [[ ! -d "$developer/Platforms/iPhoneOS.platform" ]]; then
    for app in /Applications/Xcode.app /Applications/Xcode*.app "$HOME"/Applications/Xcode*.app; do
        if [[ -d "$app/Contents/Developer/Platforms/iPhoneOS.platform" ]]; then
            developer="$app/Contents/Developer"
            break
        fi
    done
fi
if [[ ! -d "$developer/Platforms/iPhoneOS.platform" ]]; then
    echo "Install Xcode with XCTest and the iOS SDK, or set DEVELOPER_DIR to its developer directory." >&2
    exit 1
fi
export DEVELOPER_DIR="$developer"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/daymark-device-sync.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
export DAYMARK_DATABASE="$scratch/unused.sqlite"
mkdir -p "$scratch/Sources/DaymarkCore" "$scratch/Tests"
cp -R Sources/DaymarkSync "$scratch/Sources/"
cp -R Tests/DaymarkSyncTests Tests/DeviceSyncRoundTripTests "$scratch/Tests/"
cp Sources/Daymark/DeviceSync/DeviceSync.swift "$scratch/Tests/DeviceSyncRoundTripTests/"

# Run the mobile model subset in the host XCTest process. Select its iOS
# branches only in a scratch copy, keeping the sync and validation code intact.
models=()
while IFS= read -r name || [[ -n "$name" ]]; do
    [[ -n "$name" ]] || continue
    src="Sources/DaymarkCore/$name.swift"
    models+=("$src")
    sed 's/^#if !os(iOS)$/#if !DAYMARK_MOBILE_MODELS/' "$src" > "$scratch/Sources/DaymarkCore/$name.swift"
done < Mobile/Core.sources

echo "Checking the original shared sources against the iOS 17 deployment target"
sync=()
while IFS= read -r -d '' src; do sync+=("$src"); done < <(find Sources/DaymarkSync -name '*.swift' -print0)
xcrun swiftc -typecheck -whole-module-optimization -swift-version 5 \
    -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios17.0 \
    "${models[@]}" "${sync[@]}" Sources/Daymark/DeviceSync/DeviceSync.swift

cat > "$scratch/Package.swift" <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DaymarkDeviceChecks",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DaymarkSync", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "DaymarkCore", swiftSettings: [.define("DAYMARK_MOBILE_MODELS")],
                linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "DaymarkSyncTests", dependencies: ["DaymarkSync"]),
        .testTarget(name: "DeviceSyncRoundTripTests", dependencies: ["DaymarkCore", "DaymarkSync"])
    ], swiftLanguageModes: [.v5]
)
SWIFT

echo "Running isolated sync tests using $DEVELOPER_DIR"
cd "$scratch"
xcrun swift test -j 3 --disable-automatic-resolution
