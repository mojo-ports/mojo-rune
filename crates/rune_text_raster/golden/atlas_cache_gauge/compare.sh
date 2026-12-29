#!/bin/sh
# Diffs the Mojo and Rust outputs of the atlas cache gauge golden. Run from the repo root.
set -e
dir=crates/rune_text_raster/golden/atlas_cache_gauge
out=$(mktemp -d)
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$dir/cache_gauge_golden.mojo" > "$out/mojo.txt"
rustc --edition 2021 -O -o "$out/rust_bin" "$dir/rust/main.rs"
"$out/rust_bin" > "$out/rust.txt"
diff "$out/rust.txt" "$out/mojo.txt" && echo "golden diff 0"
rm -rf "$out"
