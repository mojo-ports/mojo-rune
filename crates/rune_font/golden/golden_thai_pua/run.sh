#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Compile the upstream fallback against the fixture cmap and glyph slots.
awk '
    /^#\[derive/ { copy = 1 }
    /^\/\/\/ Returns .*Thai\/Lao/ && copy { exit }
    copy
' upstream/src/crates/rune-font/src/ot/complex/thai_lao.rs > "$work_dir/thai_pua.rs"
THAI_ORACLE_DIR="$work_dir" rustc --edition=2024 -O     crates/rune_font/golden/golden_thai_pua/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data"     pixi run mojo build --target-accelerator=none -I crates -I port crates/rune_font/golden/golden_thai_pua/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s Thai PUA fallback cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
