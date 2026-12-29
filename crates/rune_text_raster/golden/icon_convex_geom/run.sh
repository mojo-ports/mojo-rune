#!/bin/sh
# Diffs the Mojo and Rust outputs of the icon convex geom golden. Run from the repo root.
# The Rust side compiles upstream icon/convex/geom.rs unchanged, next to rust/main.rs.
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
dir=crates/rune_text_raster/golden/icon_convex_geom
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$repo/upstream/src/crates/rune-text-raster/src/icon/convex/geom.rs" "$tmp/geom.rs"
cp "$repo/$dir/rust/main.rs" "$tmp/main.rs"
rustc --edition 2021 -O "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$dir/icon_convex_geom_golden.mojo" > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt" && echo "golden diff 0"
wc -l < "$tmp/rust.txt"
