#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Select the private classifier and scanner directly from the upstream module.
awk '
    /^#\[derive/ { copy = 1 }
    /^const fn cat_of/ { copy = 0 }
    /^const fn is_c\(/ { copy = 1 }
    /^\/\/\/ Splits Khmer/ { copy = 0 }
    /^fn consume_cn\(/ { copy = 1 }
    /^fn reorder_consonant_syllable\(/ { exit }
    copy { print }
' upstream/src/crates/rune-font/src/ot/complex/khmer.rs > "$work_dir/khmer_syllable.rs"
KHMER_ORACLE_DIR="$work_dir" rustc --edition=2024 -O     crates/rune_font/golden/golden_khmer_syllable/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data"     pixi run mojo build --target-accelerator=none -I crates -I port crates/rune_font/golden/golden_khmer_syllable/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s Khmer category and syllable cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
