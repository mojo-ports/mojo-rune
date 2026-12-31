#!/bin/sh
# Golden diff for part 73.6: upstream from_url/bitmap.rs (header probe, before the wasm-only WebBitmap)
# and from_url/path.rs (Rust, via rust_driver) against the Mojo ports from_url/bitmap.mojo and from_url/path.mojo.
# Upstream root: $RUNE_UPSTREAM (default: the read-only upstream checkout's crates directory).
# Usage: sh crates/rune_image/golden/from_url_bitmap/run.sh   (from the repo root)
set -e
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
GOLDEN="$ROOT/crates/rune_image/golden/from_url_bitmap"
UP="${RUNE_UPSTREAM:-$ROOT/upstream/src}/crates/rune-image/src/from_url"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Header probe: everything before the first wasm-only cfg block; inner doc lines dropped.
sed -n '1,/^#\[cfg(all($/p' "$UP/bitmap.rs" | sed '$d' | sed '/^\/\/!/d' > "$TMP/bitmap_part.rs"
sed '/^\/\/!/d' "$UP/path.rs" > "$TMP/path_part.rs"

GOLDEN_FROM_URL_DIR="$TMP" rustc --edition 2024 -O "$GOLDEN/rust_driver/src/main.rs" -o "$TMP/from_url_rust" 2>"$TMP/rustc.log" || { cat "$TMP/rustc.log"; exit 1; }
"$TMP/from_url_rust" > "$TMP/rust.txt"

cd "$ROOT"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$GOLDEN/golden_from_url_bitmap.mojo" > "$TMP/mojo.txt"

cmp "$TMP/rust.txt" "$TMP/mojo.txt"
echo "golden/from_url_bitmap: $(wc -l < "$TMP/rust.txt" | tr -d ' ') lines, diff 0"
