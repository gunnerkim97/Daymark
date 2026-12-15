#!/bin/bash
# Run the actual mobile retrieval code against synthetic notes on a Mac.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ ! -x /usr/bin/sandbox-exec ]]; then
    echo "The network sandbox is unavailable. No checks ran." >&2
    exit 1
fi
scratch="$(mktemp -d "${TMPDIR:-/tmp}/daymark-meaning.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
export DAYMARK_DATABASE="$scratch/unused.sqlite"
mkdir "$scratch/core"

# Match check-device-sync.sh's mobile model branches in a disposable copy.
while IFS= read -r name || [[ -n "$name" ]]; do
    [[ -n "$name" ]] || continue
    sed 's/^#if !os(iOS)$/#if !DAYMARK_MOBILE_MODELS/' "Sources/DaymarkCore/$name.swift" > "$scratch/core/$name.swift"
done < Mobile/Core.sources
cp scripts/embeddings/holdout.json "$scratch/"
xcrun --sdk macosx swiftc -target "$(uname -m)-apple-macosx14.0" \
    -swift-version 5 -whole-module-optimization -parse-as-library -DDEBUG -DDAYMARK_MOBILE_MODELS \
    "$scratch"/core/*.swift Mobile/Daymark/Search/PocketConnections.swift \
    Mobile/Daymark/Search/PocketMeaning.swift Mobile/Daymark/Search/PocketMeaningChecks.swift \
    scripts/mobile/MeaningCheck.swift -lsqlite3 -o "$scratch/check"
cd "$scratch"
printf 'macOS %s, %s\n' "$(sw_vers -productVersion)" "$(uname -m)"
shasum -a 256 holdout.json
/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' ./check
