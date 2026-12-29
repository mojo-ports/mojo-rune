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
cp "$repo/upstream/src/crates/rune-core/src/blake3.rs" "$tmp/blake3.rs"
cp "$repo/upstream/src/crates/rune-core/src/blake3/parallel.rs" "$tmp/parallel.rs"
cp "$repo/crates/rune_image/golden/cache_svg_fonts/main.rs" "$tmp/main.rs"
rustc --edition=2024 -D warnings "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
if [ -n "$mojo_bin" ]; then
    "$mojo_bin" run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
        crates/rune_image/golden/cache_svg_fonts/cache_svg_fonts_golden.mojo > "$tmp/mojo.txt"
else
    pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
        crates/rune_image/golden/cache_svg_fonts/cache_svg_fonts_golden.mojo > "$tmp/mojo.txt"
fi
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
