#!/bin/sh
# Golden diff for part 72.8: upstream mips/convert.rs and mips/srgb.rs (Rust, via rust_driver) against mips/convert.mojo.
# Usage: sh crates/rune_image/golden/mips_convert/run.sh   (from the repo root)
set -e
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
GOLDEN="$ROOT/crates/rune_image/golden/mips_convert"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

rustc --edition 2024 -O --crate-type lib --crate-name rune_core "$GOLDEN/rust_driver/rune_core_shim/src/lib.rs" -o "$TMP/librune_core.rlib" 2>"$TMP/rustc.log" || { cat "$TMP/rustc.log"; exit 1; }
rustc --edition 2024 -O --extern rune_core="$TMP/librune_core.rlib" "$GOLDEN/rust_driver/src/main.rs" -o "$TMP/mips_convert_rust" 2>>"$TMP/rustc.log" || { cat "$TMP/rustc.log"; exit 1; }
"$TMP/mips_convert_rust" > "$TMP/rust.txt"

cd "$ROOT"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$GOLDEN/golden_mips_convert.mojo" > "$TMP/mojo.txt"

cmp "$TMP/rust.txt" "$TMP/mojo.txt"
echo "golden/mips_convert: $(wc -l < "$TMP/rust.txt" | tr -d ' ') lines, diff 0"
