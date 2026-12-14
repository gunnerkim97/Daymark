#!/bin/bash
# Run from a clean copy of the reference Swift package. Both libraries
# must come from your own trusted builds. The fixture stays local.
set -euo pipefail
if [[ $# != 2 || ! -f "$1" || ! -f "$2" || ! -f scripts/memory/WorkspaceScale.swift ]]; then
    echo "Run from the reference checkout with the prior and current release libraries." >&2
    exit 2
fi
umask 077
mkdir -p .build
scratch=$(mktemp -d "$PWD/.build/upgrade.XXXXXXXX")
export TMPDIR="$scratch" DAYMARK_DATABASE="$scratch/unused.sqlite"
trap 'rm -r -- "$scratch"' EXIT
unset DAYMARK_E5_PORT DAYMARK_E5_FIXTURE DAYMARK_TEST_QWEN DAYMARK_TEST_MEMORY_LIBRARY
# Reuse the reference fixture through the first index. Redirect its temporary
# directory into this run and replace the one-edit study with the matched loop.
python3 -I -B - "$scratch/Upgrade.swift" <<'PY'
import sys
from pathlib import Path
src=Path("scripts/memory/WorkspaceScale.swift").read_text()
src=src[:src.index("        let directory =")] + '''
        let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let pointer = directory.appendingPathComponent("target")
        let url = directory.appendingPathComponent("Scale.sqlite")
        let db = try Database(url: url)
        let service = MemoryService(database: db)
        if FileManager.default.fileExists(atPath:pointer.path) {
            guard let uuid = UUID(uuidString: try String(contentsOf: pointer, encoding: .utf8)),
                  var target = try db.get(Note.self, id: uuid) else { throw DaymarkError("Missing fixture note.") }
            let reopened = MemoryService(database: try Database(url: url), access: .tools)
            var previous = "KestrelPilot"
            let first = try await reopened.retrieve(.init(previous, budget: .compact))
            guard first.facts.first?.evidence.first?.source.id == target.id else { throw DaymarkError("Source missing.") }
            for word in ["ZinniaPacket", "BirchPermit", "WillowBottle", "LilyPioneer", "MeridianCircuit",
                         "LavenderCrest", "HornetPeak", "BalticPoem", "KestrelPilot"] {
                target.body = "Replaced label " + word + " with approval."
                try db.save(target)
                let edited = tick
                let delta = try service.synchronize()
                print("Edit seconds", duration(edited), "sources", delta.changedSources,
                      "facts", delta.changedFacts, "rebuilt", delta.rebuilt)
                fflush(stdout)
                guard delta.changedSources == 1, delta.changedFacts == 3, !delta.rebuilt else { throw DaymarkError("Unexpected edit.") }
                let old = try await reopened.retrieve(.init(previous, budget: .compact))
                guard old.facts.isEmpty else { throw DaymarkError("Stale data.") }
                let fresh = try await reopened.retrieve(.init(word, budget: .compact))
                guard fresh.facts.first?.evidence.first?.source.id == target.id else { throw DaymarkError("Fresh source missing.") }
                previous = word
            }
            return
        }
''' + src[src.index("        var policy ="):src.index("        let open =")].replace("        let service = MemoryService(database: db)","") + '''
        try target.id.uuidString.write(to: pointer, atomically: true, encoding: .utf8)
    }
}
'''
Path(sys.argv[1]).write_text(src)
PY
swift build --target DaymarkCore -j 2 -c release
bin="$(swift build -c release --show-bin-path)"
for version in before latest; do
    mkdir -p "$scratch/$version/MacOS" "$scratch/$version/Frameworks"
    cp "$1" "$scratch/$version/Frameworks/libdaymark_memory.dylib"
    shift
done
swiftc -j 2 -O -parse-as-library -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    "$scratch/Upgrade.swift" -lsqlite3 -o "$scratch/before/MacOS/briefings"
cp "$scratch/before/MacOS/briefings" "$scratch/latest/MacOS/briefings"
mkdir "$scratch/old"
"$scratch/before/MacOS/briefings" 50000 "$scratch/old"
verify_snapshot() {
    python3 -I -B - "$scratch/old" "$1" <<'PYTAG'
from pathlib import Path
import sys
root=Path(sys.argv[1])
snaps=list(root.rglob('daymark-v1.snapshot'))
assert len(snaps)==1,snaps
assert not list(root.rglob('daymark-v1.log'))
assert not list(root.rglob('.daymark-v1.partial'))
data=snaps[0].read_bytes()
assert (bytes([0])+b'DMterm2' in data)==(sys.argv[2]=='current')
assert b'KestrelPilot' in data
assert b'BalticPoem' not in data and b'balticpoem' not in data
print(sys.argv[2],len(data))
PYTAG
}
verify_snapshot previous
for epoch in 1 2; do
    "$scratch/before/MacOS/briefings" 50000 "$scratch/old" | tee "$scratch/old$epoch.log"
    verify_snapshot previous
    "$scratch/latest/MacOS/briefings" 50000 "$scratch/old" | tee "$scratch/new$epoch.log"
    verify_snapshot current
done
python3 -I -B - "$scratch" <<'PY'
from pathlib import Path
import statistics as s
import sys
print('Run   First edit (s)   Median of next eight (s)')
for mode in ['old1','new1','old2','new2']:
    edits=[float(x.split()[2]) for x in (Path(sys.argv[1]) / (mode+'.log')).read_text().splitlines() if x.startswith('Edit seconds')]
    assert len(edits) == 9
    print(mode, f"{edits[0]:14.3f} {s.median(edits[1:]):26.4f}")
PY
