#!/bin/bash
# Build the optional read-only viewer separately. It links no Daymark workspace code.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
mkdir -p dist .build
source_dir="$PWD/Companions/Changes"
stage="$(mktemp -d "$PWD/.build/changes-package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
name="Daymark Changes.app"
app="$stage/$name"
output="Daymark-Changes.zip"
bin="$app/Contents/MacOS/DaymarkChanges"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Sample"
cp "$source_dir/Info.plist" "$app/Contents/"
cp LICENSE "$app/Contents/Resources/LICENSE"
plutil -lint "$app/Contents/Info.plist" "$source_dir/Changes.entitlements"
cp "$source_dir"/Sample/{Earlier,Later}.jsonl "$app/Contents/Resources/Sample/"
swift "$source_dir/Icon.swift" "$stage/Changes.iconset"
iconutil -c icns "$stage/Changes.iconset" -o "$app/Contents/Resources/Changes.icns"
for arch in arm64 x86_64; do
    swiftc -parse-as-library -O -swift-version 5 -target "$arch-apple-macosx14.0" \
        -module-name DaymarkChanges "$source_dir"/Sources/*.swift -o "$stage/reader-$arch"
done
lipo -create "$stage/reader-arm64" "$stage/reader-x86_64" -output "$bin"
chmod 755 "$bin"
xcrun strip -S "$bin"
lipo "$bin" -verify_arch arm64 x86_64
if LC_ALL=C grep -aqE '/(Users|private/var/folders|var/folders)/' "$bin"; then
    echo 'Remove local build paths before packaging.' >&2
    exit 1
fi
codesign --force --sign - --entitlements "$source_dir/Changes.entitlements" "$app"
codesign --verify --strict --deep "$app"
ditto -c -k --keepParent --norsrc "$app" "$stage/$output"
ditto -x -k "$stage/$output" "$stage/verify"
copy="$stage/verify/$name"
codesign --verify --strict --deep "$copy"
cmp LICENSE "$copy/Contents/Resources/LICENSE"
cmp "$bin" "$copy/Contents/MacOS/DaymarkChanges"
for sample in Earlier Later; do
    cmp "$source_dir/Sample/$sample.jsonl" "$copy/Contents/Resources/Sample/$sample.jsonl"
done
mv "$stage/$output" "dist/$output"
(cd dist; shasum -a 256 "$output" > "$output.sha256")
echo "Verified the standalone viewer in dist/$output. Local ad hoc signature only."
