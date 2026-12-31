#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export MODULAR_TELEMETRY_ENABLED=0
export MODULAR_CACHE_DIR=${MODULAR_CACHE_DIR:-"$tmp/mojo-cache"}
mojo_bin=${MOJO_BIN:-}
if [ -z "$mojo_bin" ] && [ -x "$repo/.pixi/envs/default/bin/mojo" ]; then
    mojo_bin="$repo/.pixi/envs/default/bin/mojo"
fi
cd "$repo"
if [ -n "$mojo_bin" ]; then
    "$mojo_bin" run --target-accelerator=none --Werror --fp-mode contract=off -I crates -I port \
        crates/rune_image/golden/ktx2/golden_ktx2.mojo > "$tmp/mojo.txt"
else
    pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates -I port \
        crates/rune_image/golden/ktx2/golden_ktx2.mojo > "$tmp/mojo.txt"
fi
cmp "$repo/crates/rune_image/golden/ktx2/expected.txt" "$tmp/mojo.txt"
