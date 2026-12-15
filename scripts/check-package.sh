#!/bin/bash
# Run only with a trusted local build. An ad hoc signature plus a neighboring
# checksum detects accidental damage. Neither authenticates a publisher.
set -euo pipefail
umask 077
root="$(cd "$(dirname "$0")/.." && pwd)"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$root/Resources/Info.plist")
file="${1:-$root/dist/Daymark-$version.dmg}"
if [[ $# -gt 1 || ! -f "$file" || ! -f "$file.sha256" ]]; then
    echo 'Pass a local Daymark DMG with its matching .dmg.sha256 file.' >&2
    exit 2
fi
file="$(cd "$(dirname "$file")" && pwd)/$(basename "$file")"
expected="$(awk 'NR==1 {print $1}' "$file.sha256")"
actual="$(shasum -a 256 "$file" | awk '{print $1}')"
[[ "$actual" == "$expected" && ${#actual} == 64 ]] || {
    echo 'The SHA-256 checksum does not match.' >&2
    exit 1
}
echo "SHA-256 $actual"
hdiutil verify "$file"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/daymark-check.XXXXXXXX")"
mount="$scratch/image"
mkdir "$mount"
attached=0
cleanup() {
    if (( attached )); then
        local attempt
        for attempt in 1 2 3; do
            if hdiutil detach "$mount" >/dev/null; then attached=0; break; fi
            sleep 2
        done
        if (( attached )); then
            echo "Check complete but the image is still mounted at $mount" >&2
            exit 1
        fi
    fi
    rmdir "$mount" "$scratch"
}
trap cleanup EXIT
hdiutil attach -nobrowse -noautoopen -readonly -mountpoint "$mount" "$file" >/dev/null
attached=1
app="$mount/Daymark.app"
bin="$app/Contents/MacOS"
library="$app/Contents/Frameworks/libdaymark_memory.dylib"
helper="$app/Contents/Helpers/DaymarkVector"
codesign --verify --strict --deep --verbose=2 "$app"
cmp "$root/LICENSE" "$app/Contents/Resources/LICENSE"
python3 -B - "$app/Contents/Info.plist" "$root/Mobile/Info.plist" <<'PY'
import plistlib
import sys
for name in sys.argv[1:]:
    with open(name, "rb") as stream:
        info = plistlib.load(stream)
    if info.get("NSBonjourServices") != ["_daymark-sync._tcp"] or not info.get("NSLocalNetworkUsageDescription", "").strip():
        raise SystemExit(f"Check sync discovery and local network permission in {name}")
print("Mac package and mobile project declare the same sync service and local network permission.")
PY
[[ -f "$app/Contents/Resources/DaymarkMemoryNotices.txt" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" == "$version" ]]
for sample in Earlier Later; do
    cmp "$root/Companions/Changes/Sample/$sample.jsonl" "$app/Contents/Resources/Sample/$sample.jsonl"
done
for component in "$bin/Daymark" "$bin/daymarkctl" "$library"; do
    lipo -info "$component"
    for arch in ${ARCHS:-arm64 x86_64}; do
        [[ "$arch" == arm64 || "$arch" == x86_64 ]] || exit 2
        lipo "$component" -verify_arch "$arch"
    done
done
if [[ -f "$helper" || "${DAYMARK_QWEN:-0}" == 1 ]]; then
    codesign --verify --strict "$helper"
    lipo "$helper" -verify_arch arm64
    lipo -info "$helper"
fi
# Do not allow a development dylib to mask an incomplete release.
unset DAYMARK_TEST_MEMORY_LIBRARY DAYMARK_MEMORY_LIBRARY
unset DYLD_LIBRARY_PATH DYLD_FRAMEWORK_PATH DYLD_INSERT_LIBRARIES
# The CLI tests each create, use and clean up their own temporary database.
# The path below is deliberately unusable if isolation fails.
export DAYMARK_DATABASE="$scratch/not-created/unused.sqlite"
"$bin/daymarkctl" mcp --preset memory --list-tools >/dev/null
python3 -B "$root/Tests/CLI/memory.py" "$bin/daymarkctl"
echo 'Mounted package checks passed.'
