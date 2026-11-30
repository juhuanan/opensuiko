#!/bin/sh
# The build runs tools in game/, while DISC and both environment overrides are
# interpreted from the repository root. Exercise the path actual tools inherit.
set -eu
cd "$(dirname "$0")/../.."
selected() {
    make -s --no-print-directory -f Makefile -f - "$@" print-selected-disc <<'MAKE'
print-selected-disc:
	@cd game && printf '%s\n' "$$SUIKODEN_DISC"
MAKE
}
relative='disc/alternate edition.bin'
absolute="$PWD/$relative"
unset DISC SUIKODEN_DISC SUIKODEN_ISO MAKEFLAGS MFLAGS MAKEOVERRIDES
test "$(selected DISC="$relative")" = "$absolute"
test "$(selected DISC="$absolute" SUIKODEN_DISC=wrong.bin)" = "$absolute"
test "$(SUIKODEN_DISC="$relative" selected)" = "$absolute"
test "$(SUIKODEN_ISO="$relative" selected)" = "$absolute"
test -z "$(selected)"
