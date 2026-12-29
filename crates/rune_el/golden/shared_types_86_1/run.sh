#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
dir="$repo/crates/rune_el/golden/shared_types_86_1"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export MODULAR_TELEMETRY_ENABLED=0
export MODULAR_CACHE_DIR=${MODULAR_CACHE_DIR:-"$tmp/mojo-cache"}
# The upstream file has `impl El` (builders owned by later parts) and inline tests; strip them.
sed -e "/^\/\/!/d" -e "/^impl El {/,/^}/d" -e "/^#\[cfg(test)\]/,\$d" \
    "$repo/upstream/src/crates/rune-el/src/el/anchor.rs" > "$tmp/anchor_types.rs"
ANCHOR_SRC="$tmp/anchor_types.rs" rustc --edition=2024 -D warnings \
    "$dir/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    "$dir/shared_types_86_1_golden.mojo" > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
