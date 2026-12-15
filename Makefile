.PHONY: build run check preview package
build:
	scripts/memory-library.sh
	swift build
run: build
	swift run Daymark
check:
	python3 -B scripts/memory/evidence_eval/test_eval.py
	bash -c 'source scripts/rust-environment.sh && CARGO_TARGET_DIR="$(CURDIR)/.build/memory-rust" cargo test --manifest-path MemoryEngine/Cargo.toml --locked'
	scripts/check-core.sh
	scripts/check-cli.sh
preview:
	scripts/preview.sh
package:
	scripts/package.sh
