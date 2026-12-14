#!/bin/bash
# Use an isolated Mac build. No visible windows or data from the active user.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
mkdir -p .build
src="$PWD/Companions/Changes"
out="$(mktemp -d "$PWD/.build/verify-changes.XXXXXXXX")"
echo "Comparison verification in $out"
mkdir "$out/images" "$out/exports" "$out/MacOS" "$out/Frameworks"
compiler=(swiftc -parse-as-library -warnings-as-errors)
"${compiler[@]}" "$src"/Sources/{Snapshot,Comparison}.swift "$src/Tests/ModelTests.swift" -o "$out/models"
for zone in Asia/Seoul America/New_York; do
    TZ="$zone" "$out/models" "$src/Sample"
done
"${compiler[@]}" "$src"/Sources/{Comparison,Snapshot,Passages,Reader,Browser,Details,Style,ChangeSheet}.swift \
    "$src/Tests/Preview.swift" -o "$out/preview"
"$out/preview" "$src/Sample" "$out/images"

# The test exporter alone needs DaymarkCore. Give it the same folder structure
# as the CLI, never a fallback to the developer's active application.
if [[ -z "${DAYMARK_CHANGES_TEST_CORE:-}" ]]; then
    scripts/memory-library.sh
    swift build -j 2 --target DaymarkCore
    core="$(swift build --show-bin-path)"
else
    core="$DAYMARK_CHANGES_TEST_CORE"
fi
cp "$core/libdaymark_memory.dylib" "$out/Frameworks/"
unset DAYMARK_TEST_MEMORY_LIBRARY DAYMARK_MEMORY_LIBRARY
"${compiler[@]}" -I "$core/Modules" "$core"/DaymarkCore.build/*.swift.o \
    "$src/Tests/Export.swift" -lsqlite3 -o "$out/MacOS/generate"
DAYMARK_DATABASE="$out/inactive.sqlite" "$out/MacOS/generate" "$out/exports"
"$out/models" "$out/exports"
echo "Verified a new pair of exports and native comparisons. Previews are in $out/images."
