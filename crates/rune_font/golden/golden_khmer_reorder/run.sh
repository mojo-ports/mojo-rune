#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Compile the actual private categorization, cluster merging and reordering helpers.
awk '
    /^#\[derive/ || /^const fn cat_of\(/ || /^fn reorder_consonant_syllable\(/ { copy = 1 }
    /^const fn categorize\(/ { copy = 0 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/khmer.rs > "$work_dir/khmer_reorder.rs"
awk '
    /^pub\(crate\) fn merge_cluster_range\(/ || /^pub mod glyph_mask/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/mod.rs >> "$work_dir/khmer_reorder.rs"

KHMER_REORDER_ORACLE_DIR="$work_dir" rustc --edition=2024 -O -A dead_code     crates/rune_font/golden/golden_khmer_reorder/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data"     pixi run mojo build --target-accelerator=none -I crates -I port crates/rune_font/golden/golden_khmer_reorder/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s Khmer reordering cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
