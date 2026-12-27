#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Compile the private upstream post-ccmp pass and the helpers it calls.
awk '
    /^const CAT_NON_MYANMAR:/ || /^const POS_/ { print }
    /^#\[derive/ || /^const fn cat_of\(/ ||
    /^const fn is_base\(/ || /^pub\(crate\) fn reorder\(/ ||
    /^fn reorder_consonant_syllable\(/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/myanmar.rs > "$work_dir/myanmar_reorder.rs"
awk '
    /^pub\(crate\) const INSERTION_SORT_LIMIT:/ { print }
    /^pub\(crate\) fn merge_cluster_range\(/ ||
    /^pub\(crate\) fn merge_clusters\(/ ||
    /^pub\(crate\) fn sort_by_indic_pos\(/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/mod.rs >> "$work_dir/myanmar_reorder.rs"

MYANMAR_REORDER_ORACLE_DIR="$work_dir" rustc --edition=2024 -O \
    crates/rune_font/golden/golden_myanmar_reorder/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates -I port \
    crates/rune_font/golden/golden_myanmar_reorder/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s Myanmar reordering cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
