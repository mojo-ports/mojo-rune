#!/bin/sh
# Diffs the Mojo and Rust outputs of the shared dynamic icon cache golden. Run from the repo root.
set -e
dir=crates/rune_text_raster/golden/shared_dynamic_icon_cache
out=$(mktemp -d)
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$dir/dynamic_icon_cache_golden.mojo" > "$out/mojo.txt"
CARGO_TARGET_DIR="$out/cargo-target" cargo run --offline --quiet --manifest-path "$dir/rust/Cargo.toml" > "$out/rust.txt"
if diff "$out/rust.txt" "$out/mojo.txt"; then echo "golden diff 0"; else echo "golden diff NONZERO"; exit 1; fi
echo "golden lines: $(wc -l < "$out/mojo.txt" | tr -d ' ')"
rm -rf "$out"
