#!/bin/sh
# Diffs the Mojo and Rust outputs of the shared shelf golden. Run from the repo root.
set -e
dir=crates/rune_text_raster/golden/shared_shelf
out=$(mktemp -d)
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$dir/shelf_golden.mojo" > "$out/mojo.txt"
CARGO_TARGET_DIR="$out/cargo-target" cargo run --offline --quiet --manifest-path "$dir/rust/Cargo.toml" > "$out/rust.txt"
diff "$out/rust.txt" "$out/mojo.txt" && echo "golden diff 0"
echo "golden lines: $(wc -l < "$out/mojo.txt" | tr -d ' ')"
rm -rf "$out"
