#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/memory-library.sh
export DAYMARK_TEST_MEMORY_LIBRARY="$(swift build --show-bin-path)/libdaymark_memory.dylib"
if printf 'import XCTest\n' | swiftc -typecheck - >/dev/null 2>&1; then
    exec swift test
fi
echo "Command Line Tools detected. Running test methods with local assertions."
swift build --target DaymarkCore -j 4
bin="$(swift build --show-bin-path)"
out=".build/local-tests"
mkdir -p "$out"
python3 - "$out" <<'PY'
import pathlib, re, sys
out = pathlib.Path(sys.argv[1])
for old in out.glob('*.swift'):
    old.unlink()
lines = ['import Foundation', '@main struct Runner { static func main() async throws {']
count = 0
for path in sorted(pathlib.Path('Tests/DaymarkCoreTests').glob('*.swift')):
    contents = path.read_text()
    (out/path.name).write_text(contents.replace('import XCTest', 'import Foundation'))
    case = None
    for line in contents.splitlines():
        m = re.search(r'class (\w+)\s*:\s*XCTestCase',line)
        if m: case = m.group(1)
        m = re.match(r'\s*func (test\w+)\(\)\s*([^{]*)',line)
        if not m: continue
        assert case, path
        name, attrs = m.groups()
        prefix = ('try ' if 'throws' in attrs else '') + ('await ' if 'async' in attrs else '')
        lines += [f'print("  {case}.{name}")', f'do {{ let c = {case}(); {prefix}c.{name}(); try c.cleanUp() }}']
        count += 1
assert count > 0
lines += [f'print("Passed {count} test methods with local assertions.")', '} }']
(out/'Runner.swift').write_text('\n'.join(lines))
PY
swiftc -parse-as-library -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o scripts/LocalAssertions.swift "$out"/*.swift -lsqlite3 -o "$out/suite"
"$out/suite"
