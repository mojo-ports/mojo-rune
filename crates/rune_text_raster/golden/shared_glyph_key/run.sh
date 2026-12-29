#!/bin/sh
# Diffs the Mojo and Rust outputs of the shared GlyphKey golden. Run from the repo root.
set -e
dir=crates/rune_text_raster/golden/shared_glyph_key
out=$(mktemp -d)
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$dir/shared_glyph_key_golden.mojo" > "$out/mojo.txt"
rustc --edition 2021 -O -o "$out/rust_bin" "$dir/rust/main.rs"
"$out/rust_bin" > "$out/rust.txt"
diff "$out/rust.txt" "$out/mojo.txt" && echo "golden diff 0"
echo "golden lines: $(wc -l < "$out/rust.txt")"
rm -rf "$out"
