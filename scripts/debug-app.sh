#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/memory-library.sh
swift build -j 4
dir="$PWD/.audit/desktop-session"
mkdir -p "$dir"
app="$dir/Daymark.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
mkdir -p "$app/Contents/Frameworks"
cp .build/debug/libdaymark_memory.dylib "$app/Contents/Frameworks/"
codesign --force --sign - "$app/Contents/Frameworks/libdaymark_memory.dylib"
cp Resources/Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier app.daymark.preview" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Delete :NSServices" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$app/Contents/Info.plist"
cp .build/debug/{Daymark,daymarkctl} "$app/Contents/MacOS/"
if [[ ! -f .build/Daymark.icns ]]; then
    swift scripts/Icon.swift .build/Daymark.iconset
    iconutil -c icns .build/Daymark.iconset -o .build/Daymark.icns
fi
cp .build/Daymark.icns "$app/Contents/Resources/"
codesign --force --sign - "$app/Contents/MacOS/daymarkctl"
codesign --force --sign - "$app"
export DAYMARK_DATABASE="$dir/interactive.sqlite"
exec "$app/Contents/MacOS/Daymark"
