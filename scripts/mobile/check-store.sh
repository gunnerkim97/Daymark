#!/bin/bash
# Run on an already booted simulator with a Debug preview build installed.
set -euo pipefail
if [[ $# != 2 || ! "$1" =~ ^[0-9A-Fa-f]{8}-([0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}$ || ! -d "$2" ]]; then
    echo "Usage: scripts/mobile/check-store.sh SIMULATOR_UDID /path/to/Daymark.app" >&2
    exit 2
fi
udid="$1"
app="$2"
bundle="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
[[ "$bundle" == app.daymark.mobile ]] || { echo "Expected the Daymark mobile app." >&2; exit 2; }
installed="$(xcrun simctl get_app_container "$udid" "$bundle" app)"
for package in "$app" "$installed"; do
    executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$package/Info.plist")"
    binary="$package/$executable"
    if [[ -f "$binary.debug.dylib" ]]; then binary="$binary.debug.dylib"; fi
    if ! LC_ALL=C grep -aFq 'DAYMARK_MOBILE_CHECK_ID' "$binary"; then
        echo "Install the Debug build containing the mobile preview checks." >&2
        exit 2
    fi
done
container="$(xcrun simctl get_app_container "$udid" "$bundle" data)"
token="$(uuidgen)"
report="$container/tmp/DaymarkChecks-$token.txt"
trap 'rm -f "$report"' EXIT
SIMCTL_CHILD_DAYMARK_MOBILE_PREVIEW=1 \
SIMCTL_CHILD_DAYMARK_MOBILE_CHECKS=1 \
SIMCTL_CHILD_DAYMARK_MOBILE_CHECK_ID="$token" \
SIMCTL_CHILD_DAYMARK_DATABASE="$container/tmp/$token/unused.sqlite" \
    xcrun simctl launch --terminate-running-process "$udid" "$bundle"
for ((i=0; i<300; i++)); do
    if [[ -s "$report" ]]; then
        cat "$report"
        grep -Fxq "PASS $token" "$report"
        exit 0
    fi
    sleep 0.2
done
echo "The mobile preview produced no check report within 60 seconds." >&2
exit 1
