#!/bin/bash
# Run synthetic benchmarks without opening a Daymark workspace.
set -euo pipefail
engine="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$engine/.." && pwd)"
cd "$repo"
source scripts/rust-environment.sh
cd "$engine"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$repo/.build/memory-rust}"
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"
out="$CARGO_TARGET_DIR/measurements"
mkdir -p "$out"
usage() {
  echo 'Use scale [10000|100000|1000000], edits [10000|100000|200000], contention, ann [1024..100000], encode, backfill or large [1024..1000000], fields, quality, development, associations or unshared.' >&2
  exit 2
}
[[ "$#" -le 2 ]] || usage
case "${1:-}" in
  contention)
    [[ "$#" == 1 ]] || usage
    cargo build --locked --release -j 2 --example contention
    "$CARGO_TARGET_DIR/release/examples/contention" | tee "$out/contention.json"
    exit 0
    ;;
  edits)
    size="${2:-10000}"
    case "$size" in 10000|100000|200000) ;; *) usage ;; esac
    cargo build --locked --release -j 2 --example edits
    "$CARGO_TARGET_DIR/release/examples/edits" "$size" | tee "$out/edits-$size.json"
    exit 0
    ;;
  scale)
    size="${2:-10000}"
    case "$size" in 10000|100000|1000000) ;; *) usage ;; esac
    cargo build --locked --release -j 2 --example scale
    "$CARGO_TARGET_DIR/release/examples/scale" "$size" | tee "$out/scale-$size.json"
    exit 0
    ;;
  encode|backfill|large)
    size="${2:-10000}"
    [[ "$size" =~ ^[1-9][0-9]{3,6}$ ]] || usage
    (( size >= 1024 && size <= 1000000 )) || usage
    argument="$1"
    report="$argument-$size"
    if [[ "$argument" == large && "${DAYMARK_ANN_SWEEPS-1}" != 1 ]]; then
      [[ "$DAYMARK_ANN_SWEEPS" =~ ^[2-5]$ ]] || {
        echo 'Choose 1 through 5 ANN sweeps with DAYMARK_ANN_SWEEPS.' >&2
        exit 2
      }
      report="$report-sweeps-$DAYMARK_ANN_SWEEPS"
    fi
    export DAYMARK_ANN_SCRATCH="${DAYMARK_ANN_SCRATCH:-$out/reference}"
    ;;
  ann)
    argument="${2:-10000}"
    [[ "$argument" =~ ^[1-9][0-9]{3,5}$ ]] || usage
    (( argument >= 1024 && argument <= 100000 )) || usage
    report="ann-$argument"
    ;;
  development|quality|associations|unshared|fields)
    [[ "$#" == 1 ]] || usage
    argument="$1"
    report="$1"
    ;;
  *) usage ;;
esac

cargo build --locked --release -j 2
if [[ -n "${DAYMARK_RELEASE_BIN:-}" ]]; then
  core="$DAYMARK_RELEASE_BIN"
else
  scratch="$repo/.build/memory-evaluation-swift"
  package=(--package-path "$repo" --scratch-path "$scratch" -c release)
  swift build "${package[@]}" --target DaymarkCore -j 2 >&2
  core="$(swift build "${package[@]}" --show-bin-path)"
fi
lib="$CARGO_TARGET_DIR/release"
runner="$CARGO_TARGET_DIR/swift-eval-$argument"
swiftc -Xcc -DACCELERATE_NEW_LAPACK -target "$(uname -m)-apple-macosx14.0" -swift-version 5 -O -parse-as-library \
  -import-objc-header include/daymark_memory.h -I "$core/Modules" \
  "$core"/DaymarkCore.build/*.swift.o -lsqlite3 -L "$lib" -ldaymark_memory \
  -Xlinker -rpath -Xlinker "$lib" benchmarks/*.swift -o "$runner"
"$runner" "$argument" ${size:+"$size"} | tee "$out/$report.json"
