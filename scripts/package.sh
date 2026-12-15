#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/rust-environment.sh
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
out="$PWD/dist"
mkdir -p "$out" .build
stage="$(mktemp -d "$PWD/.build/release.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/mount/Daymark.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
mkdir -p "$app/Contents/Library/LaunchAgents" "$app/Contents/Frameworks"
plutil -lint Resources/app.daymark.scheduler.plist
cp Resources/app.daymark.scheduler.plist "$app/Contents/Library/LaunchAgents/"
mkdir -p "$app/Contents/Resources/Sample"
cp Companions/Changes/Sample/{Earlier,Later}.jsonl "$app/Contents/Resources/Sample/"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"
plutil -lint "$app/Contents/Info.plist"
swift scripts/Icon.swift "$stage/Daymark.iconset"
iconutil -c icns "$stage/Daymark.iconset" -o "$app/Contents/Resources/Daymark.icns"
arches="${ARCHS:-arm64 x86_64}"
for arch in $arches; do
    [[ "$arch" == arm64 || "$arch" == x86_64 ]] || exit 2
    scripts/memory-library.sh "$arch" "$stage/memory.$arch"
    swift build -c release --arch "$arch" -j "${JOBS:-4}"
    bin="$(swift build -c release --arch "$arch" --show-bin-path)"
    for executable in Daymark daymarkctl; do
        cp "$bin/$executable" "$stage/binary-$executable.$arch"
    done
done
if [[ "${DAYMARK_QWEN:-0}" == 1 && " $arches " == *" arm64 "* ]]; then
    scripts/embeddings/native/build-helper.sh "$app/Contents"
fi
identity="${DAYMARK_SIGN_IDENTITY:--}"
args=(--force --sign "$identity")
if [[ "$identity" != "-" ]]; then
    args+=(--options runtime --timestamp)
else
    echo 'Ad hoc signature for local builds. No Developer ID or notarization.'
fi
library="$app/Contents/Frameworks/libdaymark_memory.dylib"
lipo -create "$stage/memory".* -output "$library"
lipo -info "$library"
chmod 755 "$library"
codesign "${args[@]}" "$library"
cp MemoryEngine/THIRD_PARTY.txt "$app/Contents/Resources/DaymarkMemoryNotices.txt"
rust_library="$(rustc --print sysroot)/share/doc/rust/COPYRIGHT-library.html"
if [[ -f "$rust_library" ]]; then
    cp "$rust_library" "$app/Contents/Resources/RustLibraryNotices.html"
fi
for executable in daymarkctl Daymark; do
    target="$app/Contents/MacOS/$executable"
    lipo -create "$stage/binary-$executable".* -output "$target"
    # Swift release debug symbols include absolute checkout paths. Strip
    # them from the packaged copy before signing and retain local symbols.
    xcrun strip -S "$target"
    lipo -info "$target"
    chmod 755 "$target"
    if [[ "$executable" == daymarkctl ]]; then codesign "${args[@]}" "$target"; fi
done
codesign "${args[@]}" "$app"
codesign --verify --strict --deep --verbose=2 "$app"
ln -s /Applications "$stage/mount/Applications"
name="Daymark-$version"
disk="$stage/$name.dmg"
hdiutil create -fs HFS+ -volname "Daymark" -format UDZO -srcfolder "$stage/mount" "$disk"
if [[ "$identity" != "-" ]]; then
    codesign --force --sign "$identity" --timestamp "$disk"
    if [[ -n "${DAYMARK_NOTARY_PROFILE:-}" ]]; then
        xcrun notarytool submit "$disk" --keychain-profile "$DAYMARK_NOTARY_PROFILE" --wait
        xcrun stapler staple "$disk"
        xcrun stapler validate "$disk"
    fi
fi
hdiutil verify "$disk"
# Replace only this script's build products. Stage outside the user's Applications folder.
if [[ -d "$out/Daymark.app" ]]; then mv "$out/Daymark.app" "$stage/previous.app"; fi
mv "$app" "$out/Daymark.app"
mv "$disk" "$out/$name.dmg"
(cd "$out"; shasum -a 256 "$name.dmg" > "$name.dmg.sha256")
echo "Built $out/$name.dmg"
