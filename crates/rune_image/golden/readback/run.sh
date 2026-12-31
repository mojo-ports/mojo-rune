#!/bin/sh
# Golden diff for part 72.10: upstream readback.rs free functions (Rust, via rust_driver) against readback.mojo.
# The driver includes the text of readback.rs before its `impl Image` block (run.sh extracts it to a temp file).
# Usage: sh crates/rune_image/golden/readback/run.sh   (from the repo root)
set -e
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
GOLDEN="$ROOT/crates/rune_image/golden/readback"
UP="$ROOT/upstream/src/crates/rune-image/src/readback.rs"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

sed -n '1,/^impl Image {/p' "$UP" | sed '$d' | sed '/^\/\/!/d' > "$TMP/readback_free.rs"
rustc --edition 2024 -O --crate-type lib --crate-name rune_core "$GOLDEN/rust_driver/rune_core_shim/src/lib.rs" -o "$TMP/librune_core.rlib" 2>"$TMP/rustc.log" || { cat "$TMP/rustc.log"; exit 1; }
GOLDEN_READBACK_FREE="$TMP/readback_free.rs" rustc --edition 2024 -O --extern rune_core="$TMP/librune_core.rlib" "$GOLDEN/rust_driver/src/main.rs" -o "$TMP/readback_rust" 2>>"$TMP/rustc.log" || { cat "$TMP/rustc.log"; exit 1; }
"$TMP/readback_rust" > "$TMP/rust.txt"

cd "$ROOT"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$GOLDEN/golden_readback.mojo" > "$TMP/mojo.txt"

cmp "$TMP/rust.txt" "$TMP/mojo.txt"
echo "golden/readback: $(wc -l < "$TMP/rust.txt" | tr -d ' ') lines, diff 0"
