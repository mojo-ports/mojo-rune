#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Compile Rune's private Myanmar category definitions and lookup directly.
awk '
    /^#\[derive/ { copy = 1 }
    /^const fn cat_of\(/ { exit }
    /^#\[inline\]/ { next }
    copy { print }
' upstream/src/crates/rune-font/src/ot/complex/myanmar.rs > "$work_dir/myanmar_category.rs"
MYANMAR_CATEGORY_ORACLE_DIR="$work_dir" rustc --edition=2024 -O     crates/rune_font/golden/golden_myanmar_category/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates -I port \
    crates/rune_font/golden/golden_myanmar_category/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched Myanmar categories across %s Unicode blocks.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
