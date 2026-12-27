#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Use Rune's actual mark-sort and cluster-merging functions with fixture slots.
awk '
    /^pub\(crate\) const INSERTION_SORT_LIMIT:/ { print }
    /^pub\(crate\) fn merge_cluster_range\(/ ||
    /^pub\(crate\) fn sort_marks_by_class_with_merge\(/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/mod.rs > "$work_dir/mark_sort.rs"

MARK_SORT_ORACLE_DIR="$work_dir" rustc --edition=2024 -O     crates/rune_font/golden/golden_mark_sort/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data"     pixi run mojo build --target-accelerator=none -I crates -I port crates/rune_font/golden/golden_mark_sort/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s mark-sorting cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
