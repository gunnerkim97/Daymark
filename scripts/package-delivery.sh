#!/bin/bash
# Build the optional folder verifier separately. This target has no dependency on the workspace.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
mkdir -p dist .build
source_dir="$PWD/Companions/Delivery"
stage="$(mktemp -d "$PWD/.build/delivery-package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
name="Daymark Delivery.app"
app="$stage/$name"
output="Daymark-Delivery.zip"
bin="$app/Contents/MacOS/DaymarkDelivery"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$source_dir/Info.plist" "$app/Contents/"
cp LICENSE "$app/Contents/Resources/LICENSE"
plutil -lint "$app/Contents/Info.plist" "$source_dir/Delivery.entitlements"
swift "$source_dir/Icon.swift" "$stage/Delivery.iconset"
iconutil -c icns "$stage/Delivery.iconset" -o "$app/Contents/Resources/Delivery.icns"
for arch in arm64 x86_64; do
    swiftc -parse-as-library -O -swift-version 5 -target "$arch-apple-macosx14.0" \
        -module-name DaymarkDelivery "$source_dir"/{Model,Inspector,DeliveryView,Application}.swift -o "$stage/reader-$arch"
done
lipo -create "$stage/reader-arm64" "$stage/reader-x86_64" -output "$bin"
chmod 755 "$bin"
xcrun strip -S "$bin"
lipo "$bin" -verify_arch arm64 x86_64
if LC_ALL=C grep -aqE '/(Users|private/var/folders|var/folders)/' "$bin"; then
    echo 'Remove local build paths before packaging.' >&2
    exit 1
fi
codesign --force --sign - --entitlements "$source_dir/Delivery.entitlements" "$app"
codesign --verify --strict --deep "$app"
ditto -c -k --keepParent --norsrc "$app" "$stage/$output"
ditto -x -k "$stage/$output" "$stage/verify"
copy="$stage/verify/$name"
codesign --verify --strict --deep "$copy"
cmp LICENSE "$copy/Contents/Resources/LICENSE"
cmp "$bin" "$copy/Contents/MacOS/DaymarkDelivery"
mv "$stage/$output" "dist/$output"
(cd dist; shasum -a 256 "$output" > "$output.sha256")
echo "Verified the standalone folder verifier in dist/$output. Local ad hoc signature only."
