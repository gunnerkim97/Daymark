.PHONY: build run check check-sync check-mobile preview package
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
check-sync:
	scripts/check-device-sync.sh
check-mobile:
	scripts/mobile/check.sh
preview:
	scripts/preview.sh
package:
	scripts/package.sh
