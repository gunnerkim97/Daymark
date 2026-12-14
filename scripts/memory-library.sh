#!/bin/bash
# Compile only the architecture requested by SwiftPM or the package builder.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/rust-environment.sh
arch="${1:-$(uname -m)}"
if [[ "$arch" == "arm64" ]]; then
    target=aarch64-apple-darwin
elif [[ "$arch" == "x86_64" ]]; then
    target=x86_64-apple-darwin
else
    echo "Choose arm64 or x86_64 for the Daymark memory library." >&2
    exit 2
fi
if ! command -v cargo >/dev/null || ! command -v rustc >/dev/null; then
    echo "Install Rust 1.89 or later with Cargo, then add the $target standard library." >&2
    exit 1
fi
name=libdaymark_memory.dylib
destination="${2:-$(swift build --show-bin-path)/$name}"
export MACOSX_DEPLOYMENT_TARGET=14.0
export CARGO_TARGET_DIR="$PWD/.build/memory-rust"
# Omit paths to the developer's home and package caches from the release.
cache="${CARGO_HOME:-$HOME/.cargo}"
export CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=$cache=cargo"$'\x1f'"--remap-path-prefix=$PWD=daymark"
cargo build --manifest-path MemoryEngine/Cargo.toml --locked --release \
    --target "$target" -j "${JOBS:-3}"
mkdir -p "$(dirname "$destination")"
temporary="$(mktemp "$destination.XXXXXXXX")"
cp "$CARGO_TARGET_DIR/$target/release/$name" "$temporary"
chmod 755 "$temporary"
lipo "$temporary" -verify_arch "$arch"
mv "$temporary" "$destination"
