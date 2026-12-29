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
if [ -z "$mojo_bin" ]; then
    echo "set MOJO_BIN or install the project Pixi environment" >&2
    exit 1
fi
cd "$repo"
rustc --edition=2024 -D warnings --crate-type=lib --crate-name=rune_core \
    crates/rune_el/golden/memo_cached_vrow/rune_core_shim.rs -o "$tmp/librune_core.rlib"
rustc --edition=2024 -D warnings --extern "rune_core=$tmp/librune_core.rlib" \
    crates/rune_el/golden/memo_cached_vrow/main.rs -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
"$mojo_bin" run --target-accelerator=none --Werror -I crates \
    crates/rune_el/golden/memo_cached_vrow/vrow_golden.mojo > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
