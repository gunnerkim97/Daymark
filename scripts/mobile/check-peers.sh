#!/bin/bash
# Requires a Debug Daymark preview build installed on two booted simulators.
# --host-only runs the protocol in three local processes without simulators.
# --screen verifies a task rename on both foreground screens in a separate
# trial from --timing. Saves only synthetic preview images to .audit/mobile.
set -euo pipefail
cd "$(dirname "$0")/../.."
umask 077
host_only=0
role=mac
if [[ "${1:-}" == "--timing" ]]; then role=timing; shift; fi
if [[ "$role" == mac && "${1:-}" == "--screen" ]]; then role=screen; shift; fi
udid='^[0-9A-Fa-f]{8}-([0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}$'
if [[ $# == 1 && "$1" == "--host-only" && "$role" != screen ]]; then
    host_only=1
elif [[ $# != 2 || ! "$1" =~ $udid || ! "$2" =~ $udid || "$1" == "$2" ]]; then
    echo "Usage: scripts/mobile/check-peers.sh [--timing] (--host-only | PHONE_UDID PAD_UDID)" >&2
    echo "       scripts/mobile/check-peers.sh --screen PHONE_UDID PAD_UDID" >&2
    exit 2
fi

developer="${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null || true)}"
if [[ -d "$developer/Contents/Developer" ]]; then developer="$developer/Contents/Developer"; fi
if [[ ! -d "$developer/Platforms/iPhoneSimulator.platform" ]]; then
    for app in /Applications/Xcode.app /Applications/Xcode*.app "$HOME"/Applications/Xcode*.app; do
        if [[ -d "$app/Contents/Developer/Platforms/iPhoneSimulator.platform" ]]; then
            developer="$app/Contents/Developer"
            break
        fi
    done
fi
export DEVELOPER_DIR="$developer"
if [[ "$host_only" == 0 ]]; then
    # Check both destinations before starting or terminating any app.
    python3 -B - "$1" "$2" <<'PY'
import json, subprocess, sys
devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "-j"]))["devices"]
by_id = {d["udid"].upper(): d for group in devices.values() for d in group}
for identifier, family in zip(sys.argv[1:], ("iPhone", "iPad")):
    device = by_id.get(identifier.upper(), {})
    model = device.get("deviceTypeIdentifier", "").rsplit(".", 1)[-1]
    if not model.startswith(family + "-") or device.get("state") != "Booted":
        raise SystemExit(f"Expected a booted {family} simulator. Pass the phone first and the tablet second.")
    print(f"Test destination {model}")
PY
fi
bundle=app.daymark.mobile
token="$(uuidgen)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/daymark-peer-host.XXXXXXXX")"
export DAYMARK_DATABASE="$scratch/unused.sqlite"
host="$scratch/DaymarkPeers-$token"
phone=""
pad=""
phone_pid=""
pad_pid=""
cleanup() {
    local code=$?
    if [[ "$code" != 0 ]]; then
        for label in host phone pad; do
            if [[ -n "${!label}" && -f "${!label}/state" ]]; then
                printf '%s: ' "$label" >&2
                head -c 400 "${!label}/state" >&2
            fi
        done
    fi
    if [[ "$host_only" == 1 ]]; then
        if [[ -n "$phone_pid" ]]; then kill "$phone_pid" 2>/dev/null || true; fi
        if [[ -n "$pad_pid" ]]; then kill "$pad_pid" 2>/dev/null || true; fi
    else
        if [[ -n "$phone_pid" ]]; then xcrun simctl terminate "$phone_pid" "$bundle" >/dev/null 2>&1 || true; fi
        if [[ -n "$pad_pid" ]]; then xcrun simctl terminate "$pad_pid" "$bundle" >/dev/null 2>&1 || true; fi
        if [[ -n "$phone" ]]; then rm -rf "$phone"; fi
        if [[ -n "$pad" ]]; then rm -rf "$pad"; fi
    fi
    rm -rf "$scratch"
}
trap cleanup EXIT

preview_dir() {
    local installed name binary container
    installed="$(xcrun simctl get_app_container "$1" "$bundle" app)" || return 1
    name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$installed/Info.plist")" || return 1
    binary="$installed/$name"
    if [[ -f "$binary.debug.dylib" ]]; then binary="$binary.debug.dylib"; fi
    if ! LC_ALL=C grep -aFq 'DAYMARK_MOBILE_PEER_ROLE' "$binary"; then
        echo "Install the Daymark Debug build containing PocketSyncTrial on both simulators." >&2
        return 1
    fi
    if [[ "$role" == timing ]] && ! LC_ALL=C grep -aFq 'Sync timing sample' "$binary"; then
        echo "Install the current simulator Debug build for timing checks." >&2
        return 1
    fi
    if [[ "$role" == screen ]] && ! LC_ALL=C grep -aFq 'Order paper samples' "$binary"; then
        echo "Install the current simulator Debug build for the Tasks screen checks." >&2
        return 1
    fi
    if [[ -n "${DAYMARK_PEER_APP:-}" ]] && ! cmp -s "$binary" "$DAYMARK_PEER_APP/${binary##*/}"; then
        echo "The installed Debug code differs from DAYMARK_PEER_APP. Reinstall the same app on both devices." >&2
        return 1
    fi
    shasum -a 256 "$binary" | awk '{print $1}' > "$scratch/$2.sha256" || return 1
    container="$(xcrun simctl get_app_container "$1" "$bundle" data)" || return 1
    [[ -d "$container/tmp" ]] || return 1
    mkdir "$container/tmp/DaymarkPeers-$token" || return 1
    printf '%s\n' "$container/tmp/DaymarkPeers-$token"
}

if [[ "$host_only" == 1 ]]; then
    phone="$scratch/phone/DaymarkPeers-$token"
    pad="$scratch/pad/DaymarkPeers-$token"
    mkdir -p "$phone" "$pad"
else
    phone="$(preview_dir "$1" phone)"
    pad="$(preview_dir "$2" pad)"
    if ! cmp -s "$scratch/phone.sha256" "$scratch/pad.sha256"; then
        echo "The two preview apps have different executable code. Reinstall the same build on both." >&2
        exit 2
    fi
    echo "Installed Debug code SHA-256 $(cat "$scratch/phone.sha256")"
fi
mkdir "$host" "$scratch/core"
# Build one standalone module, mirroring the mobile app's shared model list
# and imports. The transport, replica and session sources are unchanged.
while IFS= read -r name || [[ -n "$name" ]]; do
    [[ -n "$name" ]] || continue
    sed 's/^#if !os(iOS)$/#if !DAYMARK_SYNC_TRIAL_HOST/' \
        "Sources/DaymarkCore/$name.swift" > "$scratch/core/$name.swift"
done < Mobile/Core.sources
sed 's/^#if os(macOS)$/#if !DAYMARK_SYNC_TRIAL_HOST/' \
    Sources/Daymark/DeviceSync/DeviceSync.swift > "$scratch/core/DeviceSync.swift"
sources=()
while IFS= read -r -d '' src; do sources+=("$src"); done < <(find Sources/DaymarkSync -name '*.swift' -print0)
echo "Compiling the isolated Mac peer"
xcrun swiftc -swift-version 5 -parse-as-library -whole-module-optimization \
    -DDEBUG -DDAYMARK_SYNC_TRIAL_HOST -target "$(uname -m)-apple-macosx14.0" \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" "$scratch"/core/*.swift \
    "${sources[@]}" Mobile/Daymark/PocketSyncTrial.swift scripts/mobile/{PeerTrialHost,PeerScreenCheck}.swift \
    -lsqlite3 -o "$scratch/peer"

launch_preview() {
    SIMCTL_CHILD_DAYMARK_MOBILE_PREVIEW=1 \
    SIMCTL_CHILD_DAYMARK_PEER_SCREEN="$screen" \
    SIMCTL_CHILD_DAYMARK_MOBILE_PEER_TRIAL=1 \
    SIMCTL_CHILD_DAYMARK_MOBILE_PEER_ID="$token" \
    SIMCTL_CHILD_DAYMARK_MOBILE_PEER_ROLE="$2" \
    SIMCTL_CHILD_DAYMARK_DATABASE="$3/unused.sqlite" \
        xcrun simctl launch --terminate-running-process "$1" "$bundle"
}

if [[ "$host_only" == 1 ]]; then
    "$scratch/peer" "$token" phone "$phone" &
    phone_pid=$!
    "$scratch/peer" "$token" pad "$pad" &
    pad_pid=$!
else
    screen=0
    if [[ "$role" == screen ]]; then screen=1; fi
    launch_preview "$1" phone "$phone"
    phone_pid="$1"
    launch_preview "$2" pad "$pad"
    pad_pid="$2"
fi
result=0
"$scratch/peer" "$token" "$role" "$host" "$phone" "$pad" || result=$?
if [[ "$role" == screen ]]; then
    mkdir -p .audit/mobile
    captures="$(mktemp -d .audit/mobile/peer-screen.XXXXXXXX)"
    for label in phone pad; do
        for step in before after; do
            source_png="${!label}/$step.png"
            if [[ -f "$source_png" && ! -L "$source_png" ]]; then
                cp "$source_png" "$captures/$label-$step.png"
            else
                result=1
            fi
        done
    done
    echo "Synthetic Tasks window captures in $captures"
fi
if (( result != 0 )); then exit "$result"; fi
if [[ "$host_only" == 1 ]]; then
    wait "$phone_pid"
    phone_pid=""
    wait "$pad_pid"
    pad_pid=""
    echo "PASS three local host processes"
else
    echo "PASS Mac host and two simulator app processes"
fi
