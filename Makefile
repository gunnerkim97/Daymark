.PHONY: build run check preview package
build:
	swift build
run:
	swift run Daymark
check:
	scripts/check-core.sh
	scripts/check-cli.sh
preview:
	scripts/preview.sh
package:
	scripts/package.sh
