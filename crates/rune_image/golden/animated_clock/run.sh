#!/bin/sh
# Golden diff for part 79.1: upstream animated/clock.rs (Rust, via rust_driver) against
# animated/clock.mojo, over one fixed 400-step trace of AnimClock operations.
# Usage: sh crates/rune_image/golden/animated_clock/run.sh   (from the repo root)
set -e
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
GOLDEN="$ROOT/crates/rune_image/golden/animated_clock"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

rustc --edition 2024 -O "$GOLDEN/rust_driver/src/main.rs" -o "$TMP/animated_clock_rust" 2>"$TMP/rustc.log" || { cat "$TMP/rustc.log"; exit 1; }
"$TMP/animated_clock_rust" > "$TMP/rust.txt"

cd "$ROOT"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$GOLDEN/golden_animated_clock.mojo" > "$TMP/mojo.txt"

cmp "$TMP/rust.txt" "$TMP/mojo.txt"
echo "golden/animated_clock: $(wc -l < "$TMP/rust.txt" | tr -d ' ') lines, diff 0"
