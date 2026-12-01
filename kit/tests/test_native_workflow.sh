#!/bin/sh
# Exercise the actual make dependency chain without building or reading a disc.
set -eu

legacy_asset=$(find game/assets -type f -name '*.json' -print -quit)
if [ -n "$legacy_asset" ]; then
    echo "Unexpected JSON game asset: $legacy_asset" >&2
    exit 1
fi

targets='check test test-compiler-parity test-journey test-duels test-room test-battles test-demos test-world'
plan=$(make -n $targets PYTHON=__python_forbidden__ ZIG=__native_zig__)

if grep -En '^test-(items|gameplay|audio|defeat-audio|region-bgm|dice-audio|field)-compiler[[:space:]:]' Makefile kit/tools/native-compiler.mk kit/tools/legacy-python.mk; then
    echo 'Retired compiler parity target was reintroduced.' >&2
    exit 1
fi

if printf '%s\n' "$plan" | grep -En '__python_forbidden__|(^|[[:space:]/])python[0-9.]*[[:space:]]|regress\.py|rebuild_assets\.sh|kit/tools/export_|canonical-native-candidate|canonical-assets[[:space:]]*$|[[:space:]]compile-[a-z]|replay-campaign'; then
    echo 'Disc extraction, Python oracles and the full campaign replay require an explicit check.' >&2
    exit 1
fi

for step in test-compiler test-native-field test test-world; do
    if ! printf '%s\n' "$plan" | grep -Eq "__native_zig__ build .* ${step}([[:space:]]|$)"; then
        echo "Missing actual native test step: $step" >&2
        exit 1
    fi
done
printf '%s\n' "$plan" | grep -q 'suikoden-journey --check-content'
printf '%s\n' "$plan" | grep -q 'shasum -a 256 --quiet -c'

# Standalone native producers and tools must choose their native inputs at the Make entry point.
tools_plan=$(make -n prepare test-simulation-replay test-world-layer-compiler audio-data-zig defeat-audio-zig region-bgm-zig battle-sfx-zig dice-audio-zig field-audio-zig canonical-audio-zig vab-zig ledger-data-zig PYTHON=__python_forbidden__ ZIG=__native_zig__)
if printf '%s\n' "$tools_plan" | grep -En '__python_forbidden__|iso_files\.json|item_runtime_admission\.json|\.py[[:space:]]'; then
    echo 'A native tool requires Python or a migrated JSON input.' >&2
    exit 1
fi

# The real rebuild recipe must call its final verifier from the project root.
mkdir -p kit/work/scratch
scratch=$(mktemp -d "$PWD/kit/work/scratch/rebuild-recipe.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/game"
# Exercise the environment received by compilers after Make changes directory.
# In particular, GNU Make 3.81 handles override and export as separate directives.
cat > "$scratch/selection.mk" <<'MAKE'
print-image:
	@cd game && printf '%s\n' "$$SUIKODEN_DISC"
MAKE
image='disc/A folder/Europe (test).bin'
test "$(make -s -f Makefile -f "$scratch/selection.mk" print-image DISC="$image")" = "$PWD/$image"
test "$(make -s -f Makefile -f "$scratch/selection.mk" print-image DISC="$PWD/$image" SUIKODEN_DISC=wrong.bin)" = "$PWD/$image"
cat > "$scratch/Makefile" <<'MAKE'
canonical-native-candidate: ; @mkdir "$(CANONICAL_NATIVE_OUT)"
test-native-content: ; @test -d "$(CANONICAL_CONTENT)" && touch qualified
MAKE
make -s -C "$scratch" -f "$PWD/Makefile" verify-native-rebuild ZIG=true
test -f "$scratch/qualified"
echo 'PASS: routine checks exercise native tests or reuse the existing package, without extraction'
