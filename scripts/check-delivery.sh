#!/bin/bash
# Exercise the folder verifier and its hidden native window using disposable data.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
mkdir -p .build
src="$PWD/Companions/Delivery"
out="$(mktemp -d "$PWD/.build/delivery-ui.XXXXXXXX")"
echo "Delivery verification in $out"
compiler=(swiftc -swift-version 5 -warnings-as-errors -parse-as-library)
"${compiler[@]}" "$src"/{Model,Tests}.swift -o "$out/check"
TZ=Asia/Seoul "$out/check"
TZ=America/New_York "$out/check"
"${compiler[@]}" "$src"/{Model,Inspector,DeliveryView,Preview}.swift -o "$out/preview"
"$out/preview" "$out"
"$out/check" check "$out/Manifest.json" "$out/Delivery"
echo "Verified Delivery. Previews are in $out."
