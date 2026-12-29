#!/bin/sh
# Diffs the Mojo and Rust outputs of the 52.4 shared types golden (FaceKind, GpuMaskScratch). Run from the repo root.
set -e
dir=crates/rune_text_raster/golden/shared_types_52_4
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
rustc --edition 2024 -D warnings -o "$out/rust_bin" "$dir/rust/main.rs"
"$out/rust_bin" > "$out/rust.txt"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$dir/shared_types_52_4_golden.mojo" > "$out/mojo.txt"
diff "$out/rust.txt" "$out/mojo.txt" && echo "golden diff 0"
echo "golden lines: $(wc -l < "$out/rust.txt")"
