#!/usr/bin/env bash
# Isolated native candidates and freshly regenerated Python parity oracles.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
cd "$repo"
raw=${1:-"$repo/disc/Suikoden (v1.1).bin"}
iso=${2:-"$repo/disc/Suikoden (v1.1).iso"}
raw=$(cd "$(dirname "$raw")" && printf '%s/%s' "$PWD" "$(basename "$raw")")
iso=$(cd "$(dirname "$iso")" && printf '%s/%s' "$PWD" "$(basename "$iso")")
make prepare
scratch=$(mktemp -d "${SUIKODEN_BUILD_TMPDIR:-$repo/kit/work/build}/.ui-media.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
python=${PYTHON:-.venv/bin/python}

build() {
    local mode=$1 name=$2 disc=$3
    SUIKODEN_DISC="$disc" make build \
        ZIG_LOCAL_CACHE_DIR="$scratch/zig-cache" \
        ZIG_BUILD_ARGS="--build-file ui_media_build.zig test-ui-media compile-ui-media -- $mode '$scratch/$name'"
}

for mode_disc in "title:$iso" "ui:$iso" "portraits:$iso" "faces:$iso" "ending:$iso" "str:$raw" "str_attract:$iso" "movies:$raw"; do
    mode=${mode_disc%%:*}
    disc=${mode_disc#*:}
    build "$mode" "$mode-a" "$disc"
    build "$mode" "$mode-b" "$disc"
    diff -qr "$scratch/$mode-a" "$scratch/$mode-b"
done
echo "PASS: native UI/media outputs are deterministic"
